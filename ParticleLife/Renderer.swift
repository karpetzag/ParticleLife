//
//  Renderer.swift
//  ParticleLife
//
//  Created by Andrey Karpets on 26.10.2025.
//

import MetalKit

class BufferManager {
	
	var currentParticleBuffer: MTLBuffer {
		particleBuffers[bufferIndex]
	}
	
	private var bufferIndex = 0
	
	private var particleBuffers = [MTLBuffer]()
	private var uniformsBuffers = [MTLBuffer]()
	
	init(device: MTLDevice, capacity: Int) {
		for _ in 0..<capacity {
			let buffer = device.makeBuffer(length: MemoryLayout<Particle>.stride * 15_000)!
			particleBuffers.append(buffer)
		}
	}
	
	func nextBuffer() {
		bufferIndex = (bufferIndex + 1) % particleBuffers.count
	}
}

extension ParticleKind: CaseIterable {
	
	public static var allCases: [ParticleKind] = [.red, .green, .blue, .white, .purple, .yellow]
	
		var color: Color {
			switch self {
				case .green:
					return Color(0, 1, 0, 1)
				case .red:
					return Color(1, 0, 0, 1)
				case .white:
					return Color(0.3, 0.5, 0.9, 1)
				case .blue:
					return Color(0, 1, 1, 1)
				case .purple:
					return Color(1, 0, 1, 1)
//				case .cyan:
//					return Color(0, 1, 1, 1)
				case .yellow:
					return Color(1, 1, 0, 1)
//				case .some:
//					return Color(0.6, 0.5, 0.9, 1)
				@unknown default:
					return Color(0, 0, 0, 1)
			}
		}
}

class Renderer: NSObject {
	
	 private let rng = SeededRandomGenerator(seed: UInt64.random(in: .min...UInt64.max))
	//private let rng = SeededRandomGenerator(seed: 15393151048178072114)
	
	private let screenSize = Size(2400, 1600)
	
	var onPrepareNextFrameHandler: ((_ time: Float) -> [Particle])?
	var onScreenSizeChangeHander: (() -> Void)?

	private let view: MTKView
	
	private let commandQueue: MTLCommandQueue
	private let device: MTLDevice
	private let particlesPSO: MTLRenderPipelineState
	private let glowPSO: MTLRenderPipelineState
	private let quadPSO: MTLRenderPipelineState
	private let quadWithToneMappingPSO: MTLRenderPipelineState

	private var projectionMatrix: float4x4 = .identity
	
	private let semaphore = DispatchSemaphore(value: 1)
	
	private var time = CACurrentMediaTime()
	private let bufferManager: BufferManager
	
	private var glowOffscreenRT: CustomRenderTarget?
	private var mainOffscreenRT: CustomRenderTarget?

	var maxRadius: Float = 80
	
	private let computePrefixSumPSO: MTLComputePipelineState
	private let calculateNumberOfParticlesInGridCellsPSO: MTLComputePipelineState
	private let sortParticlesPSO: MTLComputePipelineState
	private let clearCountersPSO: MTLComputePipelineState
	private let calculateForcesPSO: MTLComputePipelineState
	private let calculatePositionsPSO: MTLComputePipelineState
	private let copyBufferPSO: MTLComputePipelineState
	
	private var numberOfParticlesPerCellBuffer: MTLBuffer!
	private var counterPerCellBuffer: MTLBuffer!
	private var particlesIndexOffsetsWrite: MTLBuffer!
	private var sortedParticlesBuffer: MTLBuffer!
	private var particlesBuffer: MTLBuffer!
		
	private var forcesBuffer: MTLBuffer!
	
	private var forces = Array(repeating: Force(), count: ParticleKind.allCases.count * ParticleKind.allCases.count)
	
	private lazy var particles: [Particle] = {
		var result = [Particle]()
		for i in 0..<64_000 {
			let x = rng.randomInt(in: 100...2300)
			let y = rng.randomInt(in: 100...1500)
			let type = rng.randomValue(&ParticleKind.allCases)// ParticleKind.allCases.randomElement() ?? .red
			let p = Particle(
				position: Vector2(Float(x), Float(y)),
				velocity: Vector2.zero,
				color: type.color,
				kind: type
			)
			result.append(p)
		}
		return result
	}()

	private var needsToReallocteBuffers = true
	
	init(view: MTKView) {
		self.view = view
		view.clearColor = MTLClearColor(red: 0.1, green: 0.2, blue: 0.2, alpha: 1)
		let device = MTLCreateSystemDefaultDevice()!
		commandQueue = device.makeCommandQueue()!
		
		particlesPSO = Self.makePSO(
			vertextFunctionName: "vertexShader",
			fragmentFunctionName: "fragmentShader",
			device: device,
			view: view,
			pixelFormat: .rgba16Float
		)
		glowPSO = Self.makePSO(
			vertextFunctionName: "glowVertexShader",
			fragmentFunctionName: "glowFragmentShader",
			device: device,
			view: view,
			pixelFormat: .rgba16Float
		)
		
		quadPSO = Self.makePSO(vertextFunctionName: "quadVertexShader", fragmentFunctionName: "quadFragmentShader",  device: device, view: view)
		quadWithToneMappingPSO = Self.makePSO(vertextFunctionName: "quadVertexShader", fragmentFunctionName: "quadToneMapFragmentShader", device: device, view: view)
		
		let library = device.makeDefaultLibrary()
		let computeFunction = library?.makeFunction(name: "prefixSumKernel")
		computePrefixSumPSO = try! device.makeComputePipelineState(function: computeFunction!)
		
		let calculateParticlesInCellsFunction = library?.makeFunction(name: "calculateParticlesInCells")
		calculateNumberOfParticlesInGridCellsPSO = try! device.makeComputePipelineState(function: calculateParticlesInCellsFunction!)

		let sortParticlesFunction = library?.makeFunction(name: "sortParticlesKernel")
		sortParticlesPSO = try! device.makeComputePipelineState(function: sortParticlesFunction!)
		
		let clearCountersFunction = library?.makeFunction(name: "clearCountersKernel")
		clearCountersPSO = try! device.makeComputePipelineState(function: clearCountersFunction!)
		
		let updatePositionFunction = library?.makeFunction(name: "updatePositionKernel")
		calculatePositionsPSO = try! device.makeComputePipelineState(function: updatePositionFunction!)

		let updateForcesFunction = library?.makeFunction(name: "calculateForceKernel")
		calculateForcesPSO = try! device.makeComputePipelineState(function: updateForcesFunction!)
		
		let copyBufferFunction = library?.makeFunction(name: "copyBufferKernel")
		copyBufferPSO = try! device.makeComputePipelineState(function: copyBufferFunction!)
		
		self.device = device
		self.bufferManager = BufferManager(device: device, capacity: 2)
		super.init()
		
		reloadForces()
		
		particlesBuffer = device.makeBuffer(length: MemoryLayout<Particle>.stride * particles.count)!
		sortedParticlesBuffer = device.makeBuffer(length: MemoryLayout<Particle>.stride * particles.count)!
		
		let testPBuffer = particlesBuffer.contents().bindMemory(to: Particle.self, capacity: particles.count)
		for i in 0..<particles.count {
			testPBuffer[i] = particles[i]
		}
		view.delegate = self
	}
	
	static func makePSO(
		vertextFunctionName: String,
		fragmentFunctionName: String,
		device: MTLDevice,
		view: MTKView,
		enableBlending: Bool = true,
		pixelFormat: MTLPixelFormat? = nil
	) -> MTLRenderPipelineState {
		let descriptor = MTLRenderPipelineDescriptor()
		let attachment = descriptor.colorAttachments[0]!
		
		attachment.isBlendingEnabled = enableBlending
		attachment.rgbBlendOperation = .add
		attachment.sourceRGBBlendFactor = .sourceAlpha
		attachment.destinationRGBBlendFactor = .one

		attachment.alphaBlendOperation = .add
		attachment.sourceAlphaBlendFactor = .one
		attachment.destinationAlphaBlendFactor = .one

		let library = device.makeDefaultLibrary()!
		descriptor.vertexFunction = library.makeFunction(name: vertextFunctionName)
		descriptor.fragmentFunction = library.makeFunction(name: fragmentFunctionName)
		descriptor.colorAttachments[0].pixelFormat = pixelFormat ?? view.colorPixelFormat
		return try! device.makeRenderPipelineState(descriptor: descriptor)
	}
	
	func reloadForces() {
		let forceTableSize = ParticleKind.allCases.count
		for x in 0..<forceTableSize {
			for y in 0..<forceTableSize {
				let position = y * forceTableSize + x;
				//let s = Float.random(in: 5...15)
				let s = rng.randomFloat(in: 5...15)
				forces[position] = Force(
					strength: s * (rng.randomBool() || x == y ? 1 : -3),
					maxRadius: rng.randomFloat(in: maxRadius/2.0...maxRadius),
					collisionStrength: s * 30,
					minRadius: rng.randomFloat(in: 16...24)
				)
			}
		}
		
		forcesBuffer = device.makeBuffer(bytes: &forces, length: MemoryLayout<Force>.stride * forceTableSize * forceTableSize)
	}
}

extension Renderer: MTKViewDelegate {
	
	func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
		projectionMatrix = makeProjectionMatrix(width: Float(size.width), height: Float(size.height))
		glowOffscreenRT = CustomRenderTarget(size: screenSize, device: device, pixelFormat: .rgba16Float)
		mainOffscreenRT = CustomRenderTarget(size: screenSize, device: device, pixelFormat: view.colorPixelFormat)

		onScreenSizeChangeHander?()
		
		needsToReallocteBuffers = true
	}
	
	func draw(in view: MTKView) {
		semaphore.wait()
		
		let gridProjectonMatrix = makeProjectionMatrix(width: screenSize.width, height: screenSize.height)
		
		let gridCellsInWidth = Int(ceil(Float(screenSize.x) / maxRadius))
		let gridCellsInHeight = Int(ceil(Float(screenSize.y) / maxRadius))
		let totalCellsInGrid = gridCellsInWidth * gridCellsInHeight

		let offsetsCount = totalCellsInGrid + 1
		
		func reallocateBuffers() {
			particlesIndexOffsetsWrite = device.makeBuffer(length: MemoryLayout<UInt32>.stride * offsetsCount)!
			numberOfParticlesPerCellBuffer = device.makeBuffer(length: MemoryLayout<UInt32>.stride * offsetsCount)!
			
			let size = MemoryLayout<UInt32>.stride * totalCellsInGrid
			counterPerCellBuffer = device.makeBuffer(length: size)!
		}
		
		
		if needsToReallocteBuffers {
			reallocateBuffers()
			needsToReallocteBuffers = false
		}
		
		
		let newTime = CACurrentMediaTime()
		let dt = newTime - time
		time = newTime
		
		//let particles = self.onPrepareNextFrameHandler?(Float(dt)) ?? []
		
		bufferManager.nextBuffer()
		
		guard let glowOffscreenRT else {
			semaphore.signal()
			return
		}
		
		let glowOffscreenRPD = glowOffscreenRT.makeRPD(clear: true)
		let mainOffscreenRPD = mainOffscreenRT!.makeRPD(clear: true)
		
		guard let currentDrawable = view.currentDrawable else {
			return
		}
		
		guard let buffer = commandQueue.makeCommandBuffer() else {
			return
		}
		
		guard let rpd = view.currentRenderPassDescriptor else {
			return
		}
		
		let threadsPerThreadgroup = 64
		
		let computeEndcoder = buffer.makeComputeCommandEncoder()!
		
		// Clear particles count
		
		computeEndcoder.setComputePipelineState(clearCountersPSO)
		computeEndcoder.setBuffer(numberOfParticlesPerCellBuffer, offset: 0, index: 0)
		computeEndcoder.dispatchThreads(
			MTLSize(width: offsetsCount, height: 1, depth: 1),
			threadsPerThreadgroup: MTLSize(width: threadsPerThreadgroup, height: 1, depth: 1)
		)
		
		// Calculate number of particles for each grid cell
		computeEndcoder.setComputePipelineState(calculateNumberOfParticlesInGridCellsPSO)
		computeEndcoder.setBuffer(numberOfParticlesPerCellBuffer, offset: 0, index: 0)
		computeEndcoder.setBuffer(particlesBuffer, offset: 0, index: 1)
		
		var gridSize = simd_uint2(UInt32(gridCellsInWidth), UInt32(gridCellsInHeight))
		computeEndcoder.setBytes(&gridSize, length: MemoryLayout<simd_uint2>.stride, index: 2)
		computeEndcoder.setBytes(&maxRadius, length: MemoryLayout<Float>.stride, index: 3)
		
		computeEndcoder.dispatchThreads(
			MTLSize(width: particles.count, height: 1, depth: 1),
			threadsPerThreadgroup: MTLSize(width: threadsPerThreadgroup, height: 1, depth: 1)
		)

		// Calculate prefix sum for numberOfParticlesPerCellBuffer
		computeEndcoder.setComputePipelineState(self.computePrefixSumPSO)
		
		var step = 1
		var readBuffer = numberOfParticlesPerCellBuffer
		var writeBuffer = particlesIndexOffsetsWrite
		
		while step < offsetsCount {
			computeEndcoder.setBuffer(readBuffer, offset: 0, index: 0)
			computeEndcoder.setBuffer(writeBuffer, offset: 0, index: 1)
			computeEndcoder.setBytes(&step, length: MemoryLayout<Int>.size, index: 2)

			computeEndcoder.dispatchThreads(
				MTLSize(width: offsetsCount, height: 1, depth: 1),
				threadsPerThreadgroup: MTLSize(width: threadsPerThreadgroup, height: 1, depth: 1)
			)
			
			swap(&readBuffer, &writeBuffer)
			step <<= 1
		}
		
		// Clear counters
		
		computeEndcoder.setComputePipelineState(clearCountersPSO)
		computeEndcoder.setBuffer(counterPerCellBuffer, offset: 0, index: 0)
		computeEndcoder.dispatchThreads(
			MTLSize(width: totalCellsInGrid, height: 1, depth: 1),
			threadsPerThreadgroup: MTLSize(width: threadsPerThreadgroup, height: 1, depth: 1)
		)
		
		// Sort Particles
		
		computeEndcoder.setComputePipelineState(sortParticlesPSO)
		computeEndcoder.setBuffer(particlesBuffer, offset: 0, index: 0)
		computeEndcoder.setBuffer(sortedParticlesBuffer, offset: 0, index: 1)
		
		computeEndcoder.setBuffer(counterPerCellBuffer, offset: 0, index: 2)
		
		computeEndcoder.setBuffer(readBuffer, offset: 0, index: 3)
		computeEndcoder.setBytes(&gridSize, length: MemoryLayout<simd_uint2>.stride, index: 4)
		computeEndcoder.setBytes(&maxRadius, length: MemoryLayout<Float>.stride, index: 5)
		
		computeEndcoder.dispatchThreads(
			MTLSize(width: particles.count, height: 1, depth: 1),
			threadsPerThreadgroup: MTLSize(width: threadsPerThreadgroup, height: 1, depth: 1)
		)
		
		var simParams = SimulationParams(
			dt: Float(dt),
			cellSize: maxRadius,
			gridSize: gridSize,
			screenSize: simd_float2(Float(screenSize.x), Float(screenSize.y)),
			kindCount: uint(ParticleKind.allCases.count)
		)
		
		// Update forces
		
		computeEndcoder.setComputePipelineState(calculateForcesPSO)
		computeEndcoder.setBuffer(sortedParticlesBuffer, offset: 0, index: 0)
		computeEndcoder.setBuffer(readBuffer, offset: 0, index: 1)
		computeEndcoder.setBytes(&simParams, length: MemoryLayout<SimulationParams>.stride, index: 2)
		computeEndcoder.setBuffer(forcesBuffer, offset: 0, index: 3)
		computeEndcoder.dispatchThreads(
			MTLSize(width: particles.count, height: 1, depth: 1),
			threadsPerThreadgroup: MTLSize(width: threadsPerThreadgroup, height: 1, depth: 1)
		)
		
		// Update positions
		
		computeEndcoder.setComputePipelineState(calculatePositionsPSO)
		computeEndcoder.setBuffer(sortedParticlesBuffer, offset: 0, index: 0)
		computeEndcoder.setBytes(&simParams, length: MemoryLayout<SimulationParams>.stride, index: 1)
		computeEndcoder.dispatchThreads(
			MTLSize(width: particles.count, height: 1, depth: 1),
			threadsPerThreadgroup: MTLSize(width: threadsPerThreadgroup, height: 1, depth: 1)
		)

		
		computeEndcoder.endEncoding()
		
		guard let particlesRenderEncoder = buffer.makeRenderCommandEncoder(descriptor: glowOffscreenRPD) else {
			return
		}
		
		var uniforms = Uniforms2d(
			screenSize: simd_float2(Float(screenSize.width), Float(screenSize.height)),
			projectionMatrix: gridProjectonMatrix,
			particleRadius: ParticleSimulator.radius
		)
		
		//MARK: Glow for particles
		particlesRenderEncoder.setRenderPipelineState(glowPSO)
		
		particlesRenderEncoder.setVertexBuffer(sortedParticlesBuffer, offset: 0, index: 0)
		particlesRenderEncoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms2d>.stride, index: 1)
		
		particlesRenderEncoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms2d>.stride, index: 0)
		
		particlesRenderEncoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: particles.count * 6)
		
		//MARK: Particles
		particlesRenderEncoder.setRenderPipelineState(particlesPSO)
		
		particlesRenderEncoder.setVertexBuffer(sortedParticlesBuffer, offset: 0, index: 0)
		particlesRenderEncoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms2d>.stride, index: 1)
		
		particlesRenderEncoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms2d>.stride, index: 0)

		particlesRenderEncoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: particles.count * 6)
	
		particlesRenderEncoder.endEncoding()
		
		//MARK: Draw fullscreen quad to main RT + tone mapping
		
		let quadEndcoder = buffer.makeRenderCommandEncoder(descriptor: mainOffscreenRPD)!
		quadEndcoder.setRenderPipelineState(quadWithToneMappingPSO)

		var values = Quad.quadValuesFromRect(Rect(0, 0, screenSize.width, screenSize.height))
		quadEndcoder.setVertexBytes(&values, length: MemoryLayout<Vertex>.stride * 4, index: 0)
		quadEndcoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms2d>.stride, index: 1)
		quadEndcoder.setFragmentTexture(glowOffscreenRT.texture, index: 0)
		quadEndcoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
		quadEndcoder.endEncoding()
		
		///
		
		let mainScreenEndcoder = buffer.makeRenderCommandEncoder(descriptor: rpd)!
		mainScreenEndcoder.setRenderPipelineState(quadPSO)

		var mainScreenValues = Quad.quadValuesFromRect(Rect(100, 100, screenSize.width, screenSize.height))
		
		var mainScreenUniforms = Uniforms2d(
			screenSize: simd_float2(Float(view.drawableSize.width), Float(view.drawableSize.height)),
			projectionMatrix: projectionMatrix,
			particleRadius: ParticleSimulator.radius
		)
		
		mainScreenEndcoder.setVertexBytes(&mainScreenValues, length: MemoryLayout<Vertex>.stride * 4, index: 0)
		mainScreenEndcoder.setVertexBytes(&mainScreenUniforms, length: MemoryLayout<Uniforms2d>.stride, index: 1)
		mainScreenEndcoder.setFragmentTexture(mainOffscreenRT!.texture, index: 0)
		mainScreenEndcoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
		mainScreenEndcoder.endEncoding()
		
		let blitEncoder = buffer.makeBlitCommandEncoder()
		blitEncoder?.copy(
			from: sortedParticlesBuffer,
			sourceOffset: 0,
			to: particlesBuffer,
			destinationOffset: 0,
			size: MemoryLayout<Particle>.stride * particles.count
		)
		blitEncoder?.endEncoding()
		
		buffer.present(currentDrawable)
		buffer.addCompletedHandler { _ in
			self.semaphore.signal()


		}
		buffer.commit()
		buffer.waitUntilCompleted()
	}
	
	func printContent<T>(buffer: MTLBuffer, label: String, type: T.Type, count: Int, handler: ((T) -> String)? = nil) {
		print("-Start print \(label)-")
		let values = buffer.contents().bindMemory(to: type, capacity: count)
		var result = [String]()
		for i in 0..<count {
			let printVal = handler.map { $0(values[i]) } ?? "\(values[i])"
			result.append(printVal)
		}
		let joinedResults = result.joined(separator: ",")
		print(joinedResults)
		print("-Finish print \(label)-")
	}
}

extension Renderer {
	
	private func makeProjectionMatrix(target: MTLTexture) -> float4x4 {
		makeProjectionMatrix(width: Float(target.width), height: Float(target.height))
	}

	private func makeProjectionMatrix(width: Float, height: Float) -> float4x4 {
		float4x4.makeOrhtoProjectionMatrix(
			left: 0,
			right: width,
			top: 0,
			bottom: height,
			near: 0,
			far: 1
		)
	}
}
