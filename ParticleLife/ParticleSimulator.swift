//
//  ParticleSimulator.swift
//  ParticleLife
//
//  Created by Andrey Karpets on 20.12.2025.
//

import Foundation
//
//enum ParticleKind: UInt32, CaseIterable {
//	case red = 0
//	case green = 1
//	case white = 2
//	case blue = 3
//	case purple = 4
//	case cyan = 5
//	case yellow = 6
//	case some = 7
//	var color: Color {
//		switch self {
//			case .green:
//				return Color(0, 1, 0, 1)
//			case .red:
//				return Color(1, 0, 0, 1)
//			case .white:
//				return Color(0.3, 0.5, 0.9, 1)
//			case .blue:
//				return Color(0, 0, 1, 1)
//			case .purple:
//				return Color(1, 0, 1, 1)
//			case .cyan:
//				return Color(0, 1, 1, 1)
//			case .yellow:
//				return Color(1, 1, 0, 1)
//			case .some:
//				return Color(0.6, 0.5, 0.9, 1)
//		}
//	}
//}

class ParticleSimulator {
	
	static var radius: Float = 2
	
	private let renderer: Renderer
	
	private var particles = [Particle]()
	
	private var minDistances = [[Float]]()
	private var radii = [[Float]]()
	private var forces = [[Float]]()
	
	private var maxRadius = 128
	
	var screenSize: Size = Size(109, 109)
		
	private lazy var spatialGrid = SpatialGrid(
		screenWidth: screenSize.width,
		screenHeight: screenSize.height,
		cellWidth: maxRadius,
		cellHeight: maxRadius
	)
	
	init(renderer: Renderer) {
		self.renderer = renderer
		
		reset()
		
		renderer.onPrepareNextFrameHandler = { [unowned self] dt in
			self.update(time: dt)
			return self.particles
		}
		
		renderer.onScreenSizeChangeHander = {
			self.spatialGrid.reset(
				screenWidth: self.screenSize.width,
				screenHeight: self.screenSize.height,
				cellWidth: self.maxRadius,
				cellHeight: self.maxRadius
			)
		}
		
		for i in 0..<1_00 {
			let kind = ParticleKind.allCases.randomElement() ?? .green
			var particle = Particle()
			particle.color = kind.color
			particle.position = Vector2(Float.random(in: 100...1600), Float.random(in: 100...1200))
			particle.kind = kind
			particles.append(particle)
		}
	}

	lazy var particleForces: UnsafeMutablePointer<Vector2> = {
		let result = UnsafeMutablePointer<Vector2>.allocate(capacity: particles.count)
		result.initialize(to: .zero)
		return result
	}()
	
	lazy var particleEnergy: UnsafeMutablePointer<Float> = {
		let result = UnsafeMutablePointer<Float>.allocate(capacity: particles.count)
		result.initialize(to: 0)
		return result
	}()

	
	lazy var particleNeighbours = Array(repeating: [EntityIndex](), count: particles.count)
	
	func update(time: Float) {
		spatialGrid.clear()
		
		for (index, particle) in particles.enumerated() {
			spatialGrid.add(index: index, position: particle.position)
		}
		
		let width = self.screenSize.width
		let height = self.screenSize.height
		
		particleNeighbours.withUnsafeMutableBufferPointer { neighbours in
			DispatchQueue.concurrentPerform(iterations: particles.count) { particleIndex in
				let currentParticle = particles[particleIndex]
				
				var totalForce = Vector2()
				spatialGrid.findNeighbours(position: currentParticle.position, result: &neighbours[particleIndex])
				var totalEnergy: Float = 0
				for (index, i) in neighbours[particleIndex].enumerated() {
					let anotherParticle = particles[i]
					
					guard i != particleIndex else { continue }
					var direction = anotherParticle.position - currentParticle.position
					
					if direction.x > width * 0.5 {
						direction.x -= width
					}
					else if direction.x < width * -0.5 {
						direction.x += width
					}
					if direction.y > height * 0.5 {
						direction.y -= height
					}
					else if direction.y < height * -0.5 {
						direction.y += height
					}
					
					let magnitude = length(direction)
					
					if magnitude == 0 {
						continue
					}
					
					let minDistance = minDistances[Int(currentParticle.kind.rawValue)][Int(anotherParticle.kind.rawValue)]
					let forceDistance = radii[Int(currentParticle.kind.rawValue)][Int(anotherParticle.kind.rawValue)]
					let n = direction.normalized()
					
					if magnitude < minDistance {
						let forceScaleFactor = magnitude.remap(min1: 0, max1: minDistance, min2: 1, max2: 0)
						var repulsiveForce = abs(forces[Int(currentParticle.kind.rawValue)][Int(anotherParticle.kind.rawValue)]) * -4
						repulsiveForce *= forceScaleFactor
						totalForce += n * repulsiveForce //* (2 + particleEnergy[particleIndex])
						totalEnergy += currentParticle.kind == anotherParticle.kind ? 0.01 : 0.0
					}
					else if magnitude < forceDistance {
						let forceScaleFactor = magnitude.remap(min1: 0, max1: forceDistance, min2: 1, max2: 0)
						var mainForce = forces[Int(currentParticle.kind.rawValue)][Int(anotherParticle.kind.rawValue)]
						mainForce *= forceScaleFactor
						totalForce += n * mainForce
					}
				}
				
				particleForces[particleIndex] = totalForce
				//particleEnergy[particleIndex] += min(totalEnergy, 1)
			}
		}

		for (particleIndex, particle) in particles.enumerated() {
			
			particles[particleIndex].velocity += particleForces[particleIndex] * time
			particles[particleIndex].position += particles[particleIndex].velocity * time
			
			let position = particles[particleIndex].position
			if (position.x >= width) {
				particles[particleIndex].position.x = position.x - width
			}
			else if (position.x < 0) {
				particles[particleIndex].position.x = width - abs(position.x)
			}

			if (position.y >= height) {
				particles[particleIndex].position.y = position.y - height
			}
			else if (position.y < 0) {
				particles[particleIndex].position.y = height - abs(position.y)
			}

			particles[particleIndex].velocity *= 0.85
			particleEnergy[particleIndex] *= 0.9
		}
	}
	
	func reset() {
		setupParameters()
	}
	
	private func setupParameters() {
		minDistances.removeAll()
		radii.removeAll()
		forces.removeAll()
		for kind1 in ParticleKind.allCases {
			minDistances.append([])
			forces.append([])
			radii.append([])
//			for kind2 in ParticleKind.allCases {
//				minDistances[kind1.rawValue].append(Float.random(in: 32...64))
//				var force: Float = Float.random(in: 70...120)
//				if Bool.random() && kind1 != kind2   {
//					force *= -1
//				}
//				forces[kind1.rawValue].append(force)
//				radii[kind1.rawValue].append(Float.random(in: Float(maxRadius - 32)...Float(maxRadius)))
//			}
		}
	}
}

extension Float {
	
	func remap(min1: Float, max1: Float, min2: Float, max2: Float) -> Float {
		((self - min1) / (max1 - min1)) * (max2 - min2) + min2
	}
}
