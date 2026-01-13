//
//  ShaderTypes.h
//  ParticleLife
//
//  Created by Andrey Karpets on 26.10.2025.
//

//
//  Header containing types and enum constants shared between Metal shaders and Swift/ObjC source
//
#ifndef ShaderTypes_h
#define ShaderTypes_h

#ifdef __METAL_VERSION__
#define NS_ENUM(_type, _name) enum _name : _type _name; enum _name : _type
typedef metal::int32_t EnumBackingType;
#else
#import <Foundation/Foundation.h>
typedef NSInteger EnumBackingType;
#endif

#include <simd/simd.h>

typedef struct  {
	simd_float4 position;
	simd_float2 textureCoords;
} Vertex;

typedef struct {
	simd_float2 screenSize;
	matrix_float4x4 projectionMatrix;
	float particleRadius;
} Uniforms2d;

typedef NS_ENUM(EnumBackingType, ParticleKind)
{
	ParticleKindRed = 0,
	ParticleKindGreen = 1,
	ParticleKindBlue = 2,
	ParticleKindWhite = 3,
	ParticleKindPurple = 4,
	ParticleKindYellow = 5,
};

typedef struct {
	simd_float2 position;
	simd_float2 velocity;
	ParticleKind kind;
} Particle;

typedef struct {
	float strength;
	float maxRadius;
	float collisionStrength;
	float minRadius;
} Force;

typedef struct {
	float dt;
	float cellSize;
	simd_uint2 gridSize;
	simd_float2 screenSize;
	uint kindCount;
	float pressureRadius;
	float pressureLimit;
	float pressureStrength;
	float friction;
} SimulationParams;

#endif /* ShaderTypes_h */

