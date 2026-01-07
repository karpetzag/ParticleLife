//
//  RandomGenerator.swift
//  ParticleLife
//
//  Created by Andrey Karpets on 07.01.2026.
//

import Foundation

class SeededRandomGenerator {
	
	struct Generator: RandomNumberGenerator {
		
		private var state: UInt64
		
		init(seed: UInt64) {
			self.state = seed
		}
		
		mutating func next() -> UInt64 {
			state &+= 0x9E3779B97F4A7C15
			var z = state
			z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
			z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
			return z ^ (z >> 31)
		}
	}
	
	private var generator: Generator
	
	init(seed: UInt64) {
		self.generator = Generator(seed: seed)
		print("[Seed] \(seed)")
	}
	
	func randomBool() -> Bool {
		return Bool.random(using: &generator)
	}
	
	func randomInt(in range: Range<Int>) -> Int {
		return Int.random(in: range, using: &generator)
	}
	
	func randomInt(in range: ClosedRange<Int>) -> Int {
		return Int.random(in: range, using: &generator)
	}
	
	func randomFloat(in range: Range<Float>) -> Float {
		return Float.random(in: range, using: &generator)
	}
	
	func randomFloat(in range: ClosedRange<Float>) -> Float {
		return Float.random(in: range, using: &generator)
	}
	
	func randomValue<T: RandomAccessCollection>(_ collection: inout T) -> T.Element {
		let offset = randomInt(in: 0..<collection.count)
		let index = collection.index(collection.startIndex, offsetBy: offset)
		return collection[index]
	}
}
