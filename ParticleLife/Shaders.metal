#include <metal_stdlib>
#include <simd/simd.h>

// Including header shared between this Metal shader code and Swift/C code executing Metal API commands
#import "ShaderTypes.h"

using namespace metal;

typedef struct
{
    float4 position [[position]];
    float4 color;
	float2 offset;
} ColorInOut;

typedef struct
{
	float4 position [[position]];
	float2 texCoords;
} QuadInOut;

typedef struct {

	int cellIndex;
	int cellX;
	int cellY;
	
} CellInfo;

constant int triangleIndices[6] = { 0, 1, 2, 3, 2, 1 };
constant float2 vertexPositions[4] = {
	{-1.f, -1.f},
	{1.f, -1.f},
	{-1.f, 1.f},
	{1.f, 1.f}
};

float luminance(float3 v)
{
	return dot(v, float3(0.2126f, 0.7152f, 0.0722f));
}

float3 reinhard_jodie(float3 v)
{
	float l = luminance(v);
	float3 tv = v / (1.0f + v);
	return mix(v / (1.0f + l), tv, tv);
}

float3 reinhard(float3 c, float exposure) {
	c *= exposure;
	return c / (1.0 + c);
}

float3 uncharted2_tonemap_partial(float3 x)
{
	float A = 0.15f;
	float B = 0.50f;
	float C = 0.10f;
	float D = 0.20f;
	float E = 0.02f;
	float F = 0.30f;
	return ((x*(A*x+C*B)+D*E)/(x*(A*x+B)+D*F))-E/F;
}

float3 aces_approx(float3 v)
{
	v *= 0.6f;
	float a = 2.51f;
	float b = 0.03f;
	float c = 2.43f;
	float d = 0.59f;
	float e = 0.14f;
	return clamp((v*(a*v+b))/(v*(c*v+d)+e), 0.0f, 1.0f);
}

float3 uncharted2_filmic(float3 v)
{
	float exposure_bias = 2.0f;
	float3 curr = uncharted2_tonemap_partial(v * exposure_bias);

	float3 W = float3(11.2f);
	float3 white_scale = float3(1.0f) / uncharted2_tonemap_partial(W);
	return curr * white_scale;
}

vertex QuadInOut quadVertexShader(uint vertex_id [[vertex_id]],
								  constant Vertex *values,
								  constant Uniforms2d &uniforms[[buffer(1)]]) {
	QuadInOut out;
	auto v = values[vertex_id];
	out.position = uniforms.projectionMatrix * v.position;
	out.texCoords = v.textureCoords;
	return out;
}

fragment float4 quadToneMapFragmentShader(
										  QuadInOut in [[stage_in]],
										  texture2d<float> colorMap
										  )
{
	constexpr sampler s;
	float4 color = colorMap.sample(s, in.texCoords);
	return float4(aces_approx(color.rgb), color.a);
}

fragment float4 quadFragmentShader(QuadInOut in [[stage_in]], texture2d<float> colorMap) {
	sampler s;
	float4 color = colorMap.sample(s, in.texCoords);
	return color;
}

vertex ColorInOut glowVertexShader(
								   constant Particle* in [[buffer(0)]],
								   uint vertex_id [[vertex_id]],
								   constant Uniforms2d &uniforms [[buffer(1)]],
								   constant float4 *colors [[buffer(2)]],
								   constant float &radiusMultiplier [[buffer(3)]]
								  )
{
	auto particleIndex = vertex_id / 6;
	auto vertexIndex = triangleIndices[vertex_id % 6];
	auto vertexOffset = vertexPositions[vertexIndex];
	
	ColorInOut out;
	
	auto particle = in[particleIndex];
	
	auto position = vertexOffset * uniforms.particleRadius * radiusMultiplier + particle.position;
	
	out.position = uniforms.projectionMatrix * float4(position.x, position.y, 1, 1);
	out.color = colors[particle.kind];
	out.offset = vertexOffset;
	return out;
}

fragment float4 glowFragmentShader(ColorInOut in [[stage_in]])
{
	auto l = length(in.offset);
	auto alpha = exp(-(l * l) * 10) / 8;
	return in.color * float4(1.0, 1.0, 1.0, alpha);
}

vertex ColorInOut vertexShader(constant Particle* in [[buffer(0)]],
							   uint vertex_id [[vertex_id]],
                               constant Uniforms2d & uniforms [[ buffer(1) ]],
							   constant float4 *colors [[buffer(2)]]
							   )
{
	auto particleIndex = vertex_id / 6;
	
	auto triangleIndex = triangleIndices[vertex_id % 6];
	auto vertexOffset = vertexPositions[triangleIndex] * uniforms.particleRadius;
	
    ColorInOut out;
	auto particle = in[particleIndex];
	
	float2 positionWithOffset = particle.position + vertexOffset;
	float4 resultPosition = float4(positionWithOffset.x, positionWithOffset.y, 1, 1);
	
    out.position = uniforms.projectionMatrix * resultPosition;
	out.color = colors[particle.kind];
	out.offset = vertexOffset;
    return out;
}

fragment float4 fragmentShader(ColorInOut in [[stage_in]],
							   constant Uniforms2d & uniforms [[ buffer(0) ]]
							   )
{
	auto l = length(in.offset);
	auto alpha = clamp((uniforms.particleRadius - l), 0.0, 1.0);
	auto color = float4(in.color.xyz, alpha);
    return color;
}

void kernel prefixSumKernel(
							constant uint *input[[buffer(0)]],
							device uint *output[[buffer(1)]],
							constant uint &stepSize[[buffer(2)]],
							uint positionInGrid [[thread_position_in_grid]])
{
	if(positionInGrid < stepSize) {
		output[positionInGrid] = input[positionInGrid];
	} else {
		output[positionInGrid] = input[positionInGrid - stepSize] + input[positionInGrid];
	}
}

CellInfo calculateCellInfo(simd_float2 position, simd_uint2 gridSize, float cellSize)
{
	CellInfo info;
	auto cellX = int(floor(float(position.x) / cellSize));
	auto cellY = int(floor(float(position.y) / cellSize));
	info.cellIndex = cellY * gridSize.x + cellX;
	info.cellX = cellX;
	info.cellY = cellY;
	return info;
}

void kernel copyBufferKernel(uint id [[thread_position_in_grid]],
							 constant uint *from[[buffer(0)]],
							 device uint *to[[buffer(1)]]
							 ) {
	to[id] = from[id];
}

void kernel sortParticlesKernel(uint id [[thread_position_in_grid]],
						  constant Particle *source[[buffer(0)]],
						  device Particle *output[[buffer(1)]],
						  device atomic_uint *counters[[buffer(2)]],
						  constant uint *prefixInfo[[buffer(3)]],
						  constant simd_uint2 &gridSize[[buffer(4)]],
						  constant float &cellSize[[buffer(5)]])
{
	auto particle = source[id];
	auto cellInfo = calculateCellInfo(particle.position, gridSize, cellSize);
	
	auto indexInBin = atomic_fetch_add_explicit(&counters[cellInfo.cellIndex], 1u, memory_order_relaxed);
	auto newParticleIndex = prefixInfo[cellInfo.cellIndex] + indexInBin;
	output[newParticleIndex] = particle;
}

void kernel calculateParticlesInCellsKernel(device atomic_uint *output [[buffer(0)]],
											uint id [[thread_position_in_grid]],
											constant Particle *particles [[buffer(1)]],
											constant simd_uint2 &gridSize[[buffer(2)]],
											constant float &cellSize[[buffer(3)]]) {
	auto particle = particles[id];
	auto cellInfo = calculateCellInfo(particle.position, gridSize, cellSize);

	atomic_fetch_add_explicit(&output[cellInfo.cellIndex + 1], 1u, memory_order_relaxed);
}

void kernel calculateForceKernel(uint id [[thread_position_in_grid]],
								device Particle *particles [[buffer(0)]],
								constant uint *offsets [[buffer(1)]],
								constant SimulationParams &params[[buffer(2)]],
								constant Force *forces[[buffer(3)]]
								)
{
	auto particle = particles[id];
	auto cellSize = params.cellSize;
	auto gridSizeWidth = int(params.gridSize.x);
	auto gridSizeHeight = int(params.gridSize.y);
	float friction = params.friction;
	
	auto canvasWidth = params.screenSize.x;
	auto canvasHeight = params.screenSize.y;
	
	auto cellInfo = calculateCellInfo(particle.position, params.gridSize, cellSize);
	
	auto cellX = cellInfo.cellX;
	auto cellY = cellInfo.cellY;
	
	int minX = cellX - 1;
	int maxX = cellX + 1;
	int minY = cellY - 1;
	int maxY = cellY + 1;
	
	auto positionBase = particle.kind * params.kindCount;
	
	float2 totalForce = float2(0, 0);
	
	float density = 0.0;
	float2 pressureForce = 0.0;
	float halfCanvasWidth = canvasWidth * 0.5;
	float halfCanvasHeight = canvasHeight * 0.5;
	
	for (int x = minX; x <= maxX; x++) {
		for (int y = minY; y <= maxY; y++) {
			auto realX = (x + gridSizeWidth) % gridSizeWidth;
			auto realY = (y + gridSizeHeight) % gridSizeHeight;
			
			auto cellIndex = gridSizeWidth * realY + realX;
			auto start = int(offsets[cellIndex]);
			auto end = int(offsets[cellIndex + 1]);
			
			for (int i = start; i < end; i++) {
				if (i == int(id)) {
					continue;
				}
								
				auto anotherParticle = particles[i];
				auto force = forces[positionBase + anotherParticle.kind];
				
				auto r = anotherParticle.position - particle.position;
				
				if (abs(r.x) > halfCanvasWidth) {
					r.x -= sign(r.x) * canvasWidth;
				}
				
				if (abs(r.y) > halfCanvasHeight) {
					r.y -= sign(r.y) * canvasHeight;
				}
				
				float dist2 = dot(r, r);
				float maxR2 = force.maxRadius * force.maxRadius;

				if (dist2 > 0 && dist2 < maxR2) {
					float invDist = rsqrt(dist2);
					float distance = dist2 * invDist;
					float2 n = r * invDist;
					auto attractionK = distance / force.maxRadius;
					totalForce += n * force.strength * (1 - attractionK);
					
					float minR = force.minRadius;
					float repolsiveK = clamp((minR - distance) / minR, 0.0, 1.0);
					totalForce -= n * force.collisionStrength * repolsiveK;
					
					float w = max(0.0, 1.0 - distance / params.pressureRadius);
					density += w;
					pressureForce -= n * w;
				}
			}
		}
	}
	
	float pressure = max(0.0, density - params.pressureLimit);
	totalForce += params.pressureStrength * pressure * pressureForce;
	
	particle.velocity += totalForce * params.dt;
	particle.velocity *= friction;
	
	particles[id] = particle;
}

void kernel clearCountersKernel(
								uint id [[thread_position_in_grid]],
								device atomic_uint *counters [[buffer(0)]]
								)
{
	atomic_store_explicit(&counters[id], 0, memory_order_relaxed);
}

void kernel updatePositionKernel(uint id [[thread_position_in_grid]],
								device Particle *particles [[buffer(0)]],
								constant SimulationParams &params[[buffer(1)]]
								)
{
	auto particle = particles[id];
	particle.position += particle.velocity * params.dt;
	auto width = params.screenSize.x;
	auto height = params.screenSize.y;
	
	if (particle.position.x < 0 || particle.position.x >= width) {
		particle.position.x = clamp(particle.position.x - floor(particle.position.x / width) * width, 0.0, width - 1);
	}
	
	if (particle.position.y < 0 || particle.position.y >= height) {
		particle.position.y = clamp(particle.position.y - floor(particle.position.y / height) * height, 0.0, height - 1);
	}
	
	particles[id] = particle;
}
