//
//  CustomRenderTarget.swift
//  ParticleLife
//
//  Created by Andrey Karpets on 30.12.2025.
//

import MetalKit

class CustomRenderTarget {
	
	let size: Size
	let device: MTLDevice
	let texture: MTLTexture?
		
	
	init(size: Size, device: MTLDevice, pixelFormat: MTLPixelFormat, usage: MTLTextureUsage = [.shaderRead, .renderTarget, .shaderWrite]) {
		self.size = size
		self.device = device
		self.texture = Self.makeTexture(pixelFormat: pixelFormat, screenSize: size, device: device, usage: usage)
	}
	
	func makeRPD(clear: Bool) -> MTLRenderPassDescriptor {
		let rpd = MTLRenderPassDescriptor()
		rpd.colorAttachments[0].texture = self.texture
		rpd.colorAttachments[0].loadAction = .clear
		rpd.colorAttachments[0].storeAction = .store
		rpd.colorAttachments[0].clearColor = .init(red: 0, green: 0.0, blue: 0, alpha: 1)
		
		return rpd
	}
	
	
	private static func makeTexture(
		pixelFormat: MTLPixelFormat,
		screenSize: Vector2,
		device: MTLDevice,
		usage: MTLTextureUsage = [.shaderRead, .renderTarget, .shaderWrite]
	) -> MTLTexture? {
		let descriptor = MTLTextureDescriptor.texture2DDescriptor(
			pixelFormat: pixelFormat,
			width: Int(screenSize.width),
			height: Int(screenSize.height),
			mipmapped: false
		)
		descriptor.usage = usage
		let texture = device.makeTexture(descriptor: descriptor)
		texture?.label = "Render target"
		return texture
	}
}
