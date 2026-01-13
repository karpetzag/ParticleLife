import MetalKit

class SimulationSettings {
	
	var isPaused: Bool = false
	
	var pressureRadius: Float = 100
	var pressureLimit: Float = 200
	var pressureStrength: Float = 0
	
	var friction: Float = 0.9
	
	var particleRadius: Float = 2
	
	var isGlowEnabled = true
	var glowSize: Float = 5

	static let particlesCount = 80_000
	static let maxInteractionRadius: Float = 64
	
	static let farDistanceRange: ClosedRange<Float> = 32...maxInteractionRadius
	static let farForceRange: ClosedRange<Float> = 1...15
	static let closeDistanceRange: ClosedRange<Float> = 16...32
	static let repolsiveForceMultiplier: Float = 2
}

class Renderer: NSObject {
	
	var simulationSettings = SimulationSettings()
	
	private let rng = SeededRandomGenerator(seed: UInt64.random(in: .min...UInt64.max))
	// private let rng = SeededRandomGenerator(seed: 4424139870435495037)
	
	private let screenSize = Size(1920, 1920)

	private let view: MTKView
	
	private let framesInFlight = 3
	private lazy var semaphore = DispatchSemaphore(value: framesInFlight)
	private var frameIndex = 0

	private lazy var forcesBuffers: [MTLBuffer] = {
		let size = ParticleKind.allCases.count * ParticleKind.allCases.count * MemoryLayout<Force>.stride
		var buffers = [MTLBuffer]()
		for _ in 0..<framesInFlight {
			let buffer = device.makeBuffer(length: size)
			buffers.append(buffer)
		}
		return buffers
	}()
	
	private let commandQueue: MTLCommandQueue
	private let particlesPSO: MTLRenderPipelineState
	private let glowPSO: MTLRenderPipelineState
	private let quadPSO: MTLRenderPipelineState
	private let quadWithToneMappingPSO: MTLRenderPipelineState

	private var projectionMatrix: float4x4 = .identity
		
	private var time = CACurrentMediaTime()
	
	private lazy var glowOffscreenRT = CustomRenderTarget(size: screenSize, device: device.mtlDevice, pixelFormat: .rgba16Float)
	private lazy var mainOffscreenRT = CustomRenderTarget(size: screenSize, device: device.mtlDevice, pixelFormat: .rgba16Float)
	
	private let computePrefixSumPSO: MTLComputePipelineState
	private let calculateNumberOfParticlesInGridCellsPSO: MTLComputePipelineState
	private let sortParticlesPSO: MTLComputePipelineState
	private let clearCountersPSO: MTLComputePipelineState
	private let calculateForcesPSO: MTLComputePipelineState
	private let calculatePositionsPSO: MTLComputePipelineState
	private let copyBufferPSO: MTLComputePipelineState
	
	// Holds number of particles of each grid cell
	private var numberOfParticlesPerCellBuffer: MTLBuffer
	
	// Holds number of sorted particles in each cell during sorting phase
	private var counterPerCellBuffer: MTLBuffer
	
	// Temp. buffer for prefix sum
	private var particlesIndexOffsetsTempBuffer: MTLBuffer
	
	// Sorted particlies
	private var sortedParticlesBuffer: MTLBuffer
	
	// Initial particlies
	private var particlesBuffer: MTLBuffer
			
	private var colors = ParticleKind.allCases.map { $0.color }
	
	private let device = MetalDevice()
	
	private let gridCellsInWidth: Int
	private let gridCellsInHeight: Int
	private let totalCellsInGrid: Int
	
	// Used in prefix sum, +1 for first element (always zero)
	private let offsetsCount: Int
	
	private lazy var forces = Self.makeForces(rng: rng)
	
	init(view: MTKView) {
		self.view = view
		view.clearColor = MTLClearColor(red: 0.0, green: 0.0, blue: 0.0, alpha: 1)
		view.device = device.mtlDevice
		view.colorPixelFormat = .bgra8Unorm_srgb
		commandQueue = device.mtlDevice.makeCommandQueue()!
		
		particlesPSO = Self.makePSO(
			vertextFunctionName: "vertexShader",
			fragmentFunctionName: "fragmentShader",
			device: device.mtlDevice,
			view: view,
			pixelFormat: .rgba16Float
		)
		glowPSO = Self.makePSO(
			vertextFunctionName: "glowVertexShader",
			fragmentFunctionName: "glowFragmentShader",
			device: device.mtlDevice,
			view: view,
			pixelFormat: .rgba16Float
		)
		
		quadPSO = Self.makePSO(
			vertextFunctionName: "quadVertexShader",
			fragmentFunctionName: "quadFragmentShader",
			device: device.mtlDevice,
			view: view
		)
		
		quadWithToneMappingPSO = Self.makePSO(
			vertextFunctionName: "quadVertexShader",
			fragmentFunctionName: "quadToneMapFragmentShader",
			device: device.mtlDevice,
			view: view,
			pixelFormat: .rgba16Float
		)

		computePrefixSumPSO = device.makeComputePipelineState(functionName: "prefixSumKernel")
		calculateNumberOfParticlesInGridCellsPSO = device.makeComputePipelineState(functionName: "calculateParticlesInCellsKernel")
		sortParticlesPSO = device.makeComputePipelineState(functionName: "sortParticlesKernel")
		clearCountersPSO = device.makeComputePipelineState(functionName: "clearCountersKernel")
		calculatePositionsPSO = device.makeComputePipelineState(functionName: "updatePositionKernel")
		calculateForcesPSO = device.makeComputePipelineState(functionName: "calculateForceKernel")
		copyBufferPSO = device.makeComputePipelineState(functionName: "copyBufferKernel")
		
		let offsetFromSide = 200
		var particles = [Particle]()
		for _ in 0..<SimulationSettings.particlesCount {
			let x = rng.randomInt(in: offsetFromSide...Int(screenSize.width) - offsetFromSide)
			let y = rng.randomInt(in: offsetFromSide...Int(screenSize.height) - offsetFromSide)
			let type = rng.randomValue(&ParticleKind.allCases)
			let position = Vector2(Float(x), Float(y))
			let p = Particle(
				position: position,
				velocity: .zero,
				kind: type
			)
			particles.append(p)
		}
		
		particlesBuffer = device.makeBuffer(
			bytes: particles,
			length: MemoryLayout<Particle>.stride * particles.count
		)
		
		sortedParticlesBuffer = device.makeBuffer(length: MemoryLayout<Particle>.stride * particles.count)
				
		let gridCellsInWidth = Int(ceil(Float(screenSize.x) / SimulationSettings.maxInteractionRadius))
		let gridCellsInHeight = Int(ceil(Float(screenSize.y) / SimulationSettings.maxInteractionRadius))
		let totalCellsInGrid = gridCellsInWidth * gridCellsInHeight

		let offsetsCount = totalCellsInGrid + 1
		
		particlesIndexOffsetsTempBuffer = device.makeBuffer(length: MemoryLayout<UInt32>.stride * offsetsCount)
		numberOfParticlesPerCellBuffer = device.makeBuffer(length: MemoryLayout<UInt32>.stride * offsetsCount)
		counterPerCellBuffer = device.makeBuffer(length: MemoryLayout<UInt32>.stride * totalCellsInGrid)
		
		self.gridCellsInWidth = gridCellsInWidth
		self.gridCellsInHeight = gridCellsInHeight
		self.totalCellsInGrid = totalCellsInGrid
		self.offsetsCount = offsetsCount
		
		super.init()
		
		view.delegate = self
	}
	
	private static func makePSO(
		vertextFunctionName: String,
		fragmentFunctionName: String,
		device: MTLDevice,
		view: MTKView,
		enableBlending: Bool = true,
		pixelFormat: MTLPixelFormat? = nil
	) -> MTLRenderPipelineState {
		let descriptor = MTLRenderPipelineDescriptor()
		let attachment = descriptor.colorAttachments[0]!
		
		if enableBlending {
			attachment.isBlendingEnabled = enableBlending
			attachment.rgbBlendOperation = .add
			attachment.sourceRGBBlendFactor = .sourceAlpha
			attachment.destinationRGBBlendFactor = .one

			attachment.alphaBlendOperation = .add
			attachment.sourceAlphaBlendFactor = .one
			attachment.destinationAlphaBlendFactor = .one
		}

		let library = device.makeDefaultLibrary()!
		descriptor.vertexFunction = library.makeFunction(name: vertextFunctionName)
		descriptor.fragmentFunction = library.makeFunction(name: fragmentFunctionName)
		descriptor.colorAttachments[0].pixelFormat = pixelFormat ?? view.colorPixelFormat
		return try! device.makeRenderPipelineState(descriptor: descriptor)
	}
	
	private static func makeForces(rng: SeededRandomGenerator) -> [Force] {
		var forces = Array(repeating: Force(), count: ParticleKind.allCases.count * ParticleKind.allCases.count)
		let forceTableSize = ParticleKind.allCases.count
		for x in 0..<forceTableSize {
			for y in 0..<forceTableSize {
				let position = y * forceTableSize + x;
				let s = rng.randomFloat(in: SimulationSettings.farForceRange)
				forces[position] = Force(
					strength: s * (rng.randomBool() ? 1 : -1 * SimulationSettings.repolsiveForceMultiplier),
					maxRadius: rng.randomFloat(in: SimulationSettings.farDistanceRange),
					collisionStrength: s * s * 2,
					minRadius: rng.randomFloat(in: SimulationSettings.closeDistanceRange)
				)
			}
		}
		
		return forces
	}
	
	func reloadForces() {
		forces = Self.makeForces(rng: rng)
	}
}

extension Renderer: MTKViewDelegate {
	
	func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
		projectionMatrix = makeProjectionMatrix(width: Float(size.width), height: Float(size.height))
	}
	
	func draw(in view: MTKView) {
		semaphore.wait()
		
		let newTime = CACurrentMediaTime()
		let dt = newTime - time
		time = newTime
		
		if simulationSettings.isPaused {
			semaphore.signal()
			return
		}
						
		let glowOffscreenRPD = glowOffscreenRT.makeRPD(clear: true)
		let mainOffscreenRPD = mainOffscreenRT.makeRPD(clear: true)
		
		guard let currentDrawable = view.currentDrawable,
			  let buffer = commandQueue.makeCommandBuffer(),
			  let rpd = view.currentRenderPassDescriptor else {
			return
		}
		
		frameIndex = (frameIndex + 1) % 3
		
		let threadsPerThreadgroup = 128
		
		let computeEndcoder = buffer.makeComputeCommandEncoder()!
		
		var maxInteractionRadius = SimulationSettings.maxInteractionRadius
		let particlesCount = SimulationSettings.particlesCount
		
		let forcesBuffer = forcesBuffers[frameIndex].contents().bindMemory(to: Force.self, capacity: forces.count)
		for (index, force) in forces.enumerated() {
			forcesBuffer[index] = force
		}
		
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
		computeEndcoder.setBytes(&maxInteractionRadius, length: MemoryLayout<Float>.stride, index: 3)
		
		computeEndcoder.dispatchThreads(
			MTLSize(width: particlesCount, height: 1, depth: 1),
			threadsPerThreadgroup: MTLSize(width: threadsPerThreadgroup, height: 1, depth: 1)
		)

		// Calculate prefix sum for numberOfParticlesPerCellBuffer
		// step is 1 since first element in result should be zero, offsetsCount is gridWidth * gridHeight + 1
		// in the end, readBuffer will contain final result
		
		// Final result is array of offsets, ex. [0, 4, 5, 10, 3...].
		// Index of array is index of grid cell, value is index of particles in sortedParticlesBuffer
		computeEndcoder.setComputePipelineState(self.computePrefixSumPSO)
		
		var step = 1
		var readBuffer = numberOfParticlesPerCellBuffer
		var writeBuffer = particlesIndexOffsetsTempBuffer
		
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
		computeEndcoder.setBytes(&maxInteractionRadius, length: MemoryLayout<Float>.stride, index: 5)
		
		computeEndcoder.dispatchThreads(
			MTLSize(width: particlesCount, height: 1, depth: 1),
			threadsPerThreadgroup: MTLSize(width: threadsPerThreadgroup, height: 1, depth: 1)
		)
		
		var simParams = SimulationParams(
			dt: Float(dt),
			cellSize: maxInteractionRadius,
			gridSize: gridSize,
			screenSize: simd_float2(Float(screenSize.x), Float(screenSize.y)),
			kindCount: uint(ParticleKind.allCases.count),
			pressureRadius: simulationSettings.pressureRadius,
			pressureLimit: simulationSettings.pressureLimit,
			pressureStrength: simulationSettings.pressureStrength,
			friction: simulationSettings.friction
		)
		
		// Update forces
		
		computeEndcoder.setComputePipelineState(calculateForcesPSO)
		computeEndcoder.setBuffer(sortedParticlesBuffer, offset: 0, index: 0)
		computeEndcoder.setBuffer(readBuffer, offset: 0, index: 1)
		computeEndcoder.setBytes(&simParams, length: MemoryLayout<SimulationParams>.stride, index: 2)
		computeEndcoder.setBuffer(forcesBuffers[frameIndex], offset: 0, index: 3)
		computeEndcoder.dispatchThreads(
			MTLSize(width: particlesCount, height: 1, depth: 1),
			threadsPerThreadgroup: MTLSize(width: threadsPerThreadgroup, height: 1, depth: 1)
		)
		
		// Update positions
		
		computeEndcoder.setComputePipelineState(calculatePositionsPSO)
		computeEndcoder.setBuffer(sortedParticlesBuffer, offset: 0, index: 0)
		computeEndcoder.setBytes(&simParams, length: MemoryLayout<SimulationParams>.stride, index: 1)
		computeEndcoder.dispatchThreads(
			MTLSize(width: particlesCount, height: 1, depth: 1),
			threadsPerThreadgroup: MTLSize(width: threadsPerThreadgroup, height: 1, depth: 1)
		)
		
		computeEndcoder.endEncoding()

		guard let particlesRenderEncoder = buffer.makeRenderCommandEncoder(descriptor: glowOffscreenRPD) else {
			semaphore.signal()
			return
		}
		
		let gridProjectonMatrix = makeProjectionMatrix(width: screenSize.width, height: screenSize.height)
		var uniforms = Uniforms2d(
			screenSize: simd_float2(Float(screenSize.width), Float(screenSize.height)),
			projectionMatrix: gridProjectonMatrix,
			particleRadius: simulationSettings.particleRadius
		)
		
		// Glow for particles
		if simulationSettings.isGlowEnabled {
			var glowSize = simulationSettings.glowSize
			particlesRenderEncoder.setRenderPipelineState(glowPSO)
			
			particlesRenderEncoder.setVertexBuffer(sortedParticlesBuffer, offset: 0, index: 0)
			particlesRenderEncoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms2d>.stride, index: 1)
			particlesRenderEncoder.setVertexBytes(&colors, length: MemoryLayout<Color>.stride * colors.count, index: 2)
			particlesRenderEncoder.setVertexBytes(&glowSize, length: MemoryLayout<Float>.stride, index: 3)

			particlesRenderEncoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms2d>.stride, index: 0)
			
			particlesRenderEncoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: particlesCount * 6)
			
		}

		// Particles
		particlesRenderEncoder.setRenderPipelineState(particlesPSO)
		
		particlesRenderEncoder.setVertexBuffer(sortedParticlesBuffer, offset: 0, index: 0)
		particlesRenderEncoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms2d>.stride, index: 1)
		particlesRenderEncoder.setVertexBytes(&colors, length: MemoryLayout<Color>.stride * colors.count, index: 2)
		particlesRenderEncoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms2d>.stride, index: 0)

		particlesRenderEncoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: particlesCount * 6)
	
		particlesRenderEncoder.endEncoding()
		
		// Draw quad to RT + tone mapping
		
		let quadEndcoder = buffer.makeRenderCommandEncoder(descriptor: mainOffscreenRPD)!
		quadEndcoder.setRenderPipelineState(quadWithToneMappingPSO)

		var values = Quad.quadValuesFromRect(Rect(0, 0, screenSize.width, screenSize.height))
		quadEndcoder.setVertexBytes(&values, length: MemoryLayout<Vertex>.stride * 4, index: 0)
		quadEndcoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms2d>.stride, index: 1)
		quadEndcoder.setFragmentTexture(glowOffscreenRT.texture, index: 0)
		quadEndcoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
		quadEndcoder.endEncoding()
		
		// Draw to main RT
		
		let mainScreenEndcoder = buffer.makeRenderCommandEncoder(descriptor: rpd)!
		mainScreenEndcoder.setRenderPipelineState(quadPSO)

		let offsetX = (Float(view.drawableSize.width) - screenSize.width) * 0.5
		let offsetY = (Float(view.drawableSize.height) - screenSize.height) * 0.5
		var mainScreenValues = Quad.quadValuesFromRect(Rect(offsetX, offsetY, screenSize.width, screenSize.height))
		
		var mainScreenUniforms = Uniforms2d(
			screenSize: simd_float2(Float(view.drawableSize.width), Float(view.drawableSize.height)),
			projectionMatrix: projectionMatrix,
			particleRadius: simulationSettings.particleRadius
		)
		
		mainScreenEndcoder.setVertexBytes(&mainScreenValues, length: MemoryLayout<Vertex>.stride * 4, index: 0)
		mainScreenEndcoder.setVertexBytes(&mainScreenUniforms, length: MemoryLayout<Uniforms2d>.stride, index: 1)
		mainScreenEndcoder.setFragmentTexture(mainOffscreenRT.texture, index: 0)
		mainScreenEndcoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
		mainScreenEndcoder.endEncoding()
	
		
		let blitEncoder = buffer.makeBlitCommandEncoder()
		blitEncoder?.copy(
			from: sortedParticlesBuffer,
			sourceOffset: 0,
			to: particlesBuffer,
			destinationOffset: 0,
			size: MemoryLayout<Particle>.stride * particlesCount
		)
		blitEncoder?.endEncoding()
		
		
		buffer.present(currentDrawable)
		buffer.addCompletedHandler { _ in
			self.semaphore.signal()
		}
		buffer.commit()
	}
}

private extension Renderer {
	
	func makeProjectionMatrix(target: MTLTexture) -> float4x4 {
		makeProjectionMatrix(width: Float(target.width), height: Float(target.height))
	}

	func makeProjectionMatrix(width: Float, height: Float) -> float4x4 {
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
