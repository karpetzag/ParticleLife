import MetalKit

class MetalDevice {
	
	private(set) lazy var library = mtlDevice.makeDefaultLibrary()!
	let mtlDevice: MTLDevice!
	
	init() {
		self.mtlDevice = MTLCreateSystemDefaultDevice()!
	}
	
	func makeComputePipelineState(functionName: String) -> MTLComputePipelineState {
		guard let function = library.makeFunction(name: functionName),
			  let pso = try? mtlDevice.makeComputePipelineState(function: function) else {
			fatalError("Failed to make pipeline state from library with function name: \(functionName)")
		}
		
		return pso
	}
	
	func makeBuffer(length: Int) -> MTLBuffer {
		guard let buffer = mtlDevice.makeBuffer(length: length) else {
			fatalError("Failed to make MTLBuffer")
		}
		
		return buffer
	}
	
	func makeBuffer(bytes: UnsafeRawPointer, length: Int) -> MTLBuffer {
		guard let buffer = mtlDevice.makeBuffer(bytes: bytes, length: length) else {
			fatalError("Failed to make MTLBuffer")
		}
		
		return buffer
	}
}
