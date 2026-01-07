//
//  ComputeShader.swift
//  ParticleLife
//
//  Created by Andrey Karpets on 05.01.2026.
//

import MetalKit

class ComputeShader {
	
	private var pipelineState: MTLComputePipelineState!
	private let device: MTLDevice
	
	init (device: MTLDevice) {
		self.device = device
	}
	
	func encode(commandBuffer: MTLCommandBuffer, encoder: MTLComputeCommandEncoder) {
		
	}
}
