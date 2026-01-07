//
//  Shaders.metal
//  ParticleLife
//
//  Created by Andrey Karpets on 26.10.2025.
//

// File for Metal kernel and shader functions

#include <metal_stdlib>
#include <simd/simd.h>

// Including header shared between this Metal shader code and Swift/C code executing Metal API commands
#import "ShaderTypes.h"

using namespace metal;

typedef struct
{
    float4 position [[position]];
    float4 color;
	float2 offset [[user(locn0)]];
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
	
}CellInfo;

constant int triangleIndices[6] = { 0, 1, 2, 3, 2, 1 };
constant float2 vertexPositions[4] = {
	{-1.f, -1.f},
	{1.f, -1.f},
	{-1.f, 1.f},
	{1.f, 1.f}
};

float3 tonemap(float3 c, float exposure) {
	c *= exposure;
	return c / (1.0 + c);
}

float3 tonemapFilmic(float3 x) {
	const float A = 0.15;
	const float B = 0.50;
	const float C = 0.10;
	const float D = 0.20;
	const float E = 0.02;
	const float F = 0.30;

	return ((x*(A*x+C*B)+D*E)/(x*(A*x+B)+D*F)) - E/F;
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

fragment float4 quadToneMapFragmentShader(QuadInOut in [[stage_in]], texture2d<float> colorMap) {
	sampler s;
	float4 color = colorMap.sample(s, in.texCoords);
	return float4(tonemap(color.rgb, 2.0), color.a);
}

fragment float4 quadFragmentShader(QuadInOut in [[stage_in]], texture2d<float> colorMap) {
	sampler s;
	float4 color = colorMap.sample(s, in.texCoords);
	return color;
}

vertex ColorInOut glowVertexShader(
								  constant Particle* in [[buffer(0)]],
								  uint vertex_id [[vertex_id]],
								  constant Uniforms2d &uniforms [[buffer(1)]]
								  )
{
	auto particleIndex = vertex_id / 6;
	auto vertexIndex = triangleIndices[vertex_id % 6];
	auto vertexOffset = vertexPositions[vertexIndex];
	
	ColorInOut out;
	
	auto particle = in[particleIndex];
	
	auto position = vertexOffset * uniforms.particleRadius * 5 + particle.position;
	
	out.position = uniforms.projectionMatrix * float4(position.x, position.y, 1, 1);
	out.color = particle.color;
	out.offset = vertexOffset;
	return out;
}

fragment float4 glowFragmentShader(ColorInOut in [[stage_in]], constant Uniforms2d &uniforms [[buffer(0)]])
{
	auto l = length(in.offset);
	auto alpha = exp(-8.0 * l * l) / 3;
	return in.color * float4(1.0, 1.0, 1.0, alpha);
}

vertex ColorInOut vertexShader(constant Particle* in [[buffer(0)]],
							   uint vertex_id [[vertex_id]],
                               constant Uniforms2d & uniforms [[ buffer(1) ]])
{
	auto particleIndex = vertex_id / 6;
	
	auto triangleIndex = triangleIndices[vertex_id % 6];
	auto vertexOffset = vertexPositions[triangleIndex] * uniforms.particleRadius;
	
    ColorInOut out;
	auto particle = in[particleIndex];
	
	float2 positionWithOffset = particle.position + vertexOffset;
	float4 resultPosition = float4(positionWithOffset.x, positionWithOffset.y, 1, 1);
	
    out.position = uniforms.projectionMatrix * resultPosition;
	out.color = particle.color;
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
//	auto binIndex = counters[cellInfo.cellIndex];
//	
//	let indexInBin = atomicAdd(&binSize[binIndex], 1);
//
//		// Write the particle into the sorted array
//	let newParticleIndex = binOffset[binIndex] + indexInBin;
//	destination[newParticleIndex] = particle;
	
//	if (globalOffset >= 512) {
//		metal::os_log_default.log_error(
//		"Sort, offset %d,  id %d, size %f, gw %d, gh %d, cellIndex %d", globalOffset, id, cellSize, gridSize.x, gridSize.y, cellInfo.cellIndex
//		);
//	}
//	auto localOffset = atomic_fetch_add_explicit(&counters[globalOffset], 1, memory_order_relaxed);
	// output[globalOffset + localOffset] = particle;
}

float remap(float value, float min1, float max1, float min2, float max2) {
	return ((value - min1) / (max1 - min1)) * (max2 - min2) + min2;
}

void kernel calculateParticlesInCells(device atomic_uint *output [[buffer(0)]],
									  uint id [[thread_position_in_grid]],
									  constant Particle *particles [[buffer(1)]],
									  constant simd_uint2 &gridSize[[buffer(2)]],
									  constant float &cellSize[[buffer(3)]]) {
	auto particle = particles[id];
	auto cellInfo = calculateCellInfo(particle.position, gridSize, cellSize);
	
//	if (particle.position.x < 0 || particle.position.x >= 2400 || particle.position.y < 0 || particle.position.y >= 1600) {
//		metal::os_log_default.log_error(
//			"Calc, x %f y%f", particle.position.x, particle.position.y
//		);
//	}
	
	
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
	
	auto canvasWidth = params.screenSize.x;
	auto canvasHeight = params.screenSize.y;
	
	auto cellInfo = calculateCellInfo(particle.position, params.gridSize, cellSize);
	
	auto cellX = cellInfo.cellX;
	auto cellY = cellInfo.cellY;
	
//	int minX = max(cellX - 1, 0);
//	int maxX = min(cellX + 1, gridSizeWidth - 1);
//	int minY = max(cellY - 1, 0);
//	int maxY = min(cellY + 1, gridSizeHeight - 1);
	
	int minX = cellX - 1;
	int maxX = cellX + 1;
	int minY = cellY - 1;
	int maxY = cellY + 1;
	
	auto positionBase = particle.kind * params.kindCount;
	
	float2 totalForce = float2(0, 0);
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
				
				if (abs(r.x) > canvasWidth * 0.5) {
					r.x -= sign(r.x) * canvasWidth;
				}
				
				if (abs(r.y) > canvasHeight * 0.5) {
					r.y -= sign(r.y) * canvasHeight;
				}
				
				auto distance = length(r);
				if (distance > 0 && distance < force.maxRadius) {
					auto n = r / distance;
					auto attractionK = distance / force.maxRadius;
					totalForce += n * force.strength * (1 - attractionK);
					if (distance < force.minRadius) {
						auto k = (1 - distance / force.minRadius);
						totalForce -= n * force.collisionStrength * k;
					}
				}
			}
		}
	}

	
	particle.velocity += totalForce * params.dt;
	particle.velocity *= 0.95;
	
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
	
	if (particle.position.x < 0) {
		particle.position.x += width;
	}

	if (particle.position.x >= width) {
		particle.position.x -= width;
	}
	
	if (particle.position.y < 0) {
		particle.position.y += height;
	}
	
	if (particle.position.y >= height) {
		particle.position.y -= height;
	}
	
	particles[id] = particle;
}
