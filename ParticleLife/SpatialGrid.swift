//
//  SpatialGrid.swift
//  ParticleLife
//
//  Created by Andrey Karpets on 28.12.2025.
//

import Foundation

typealias EntityIndex = Int

class SpatialGrid {
	
	var cellWidth: Int = 0
	var cellHeight: Int = 0
	
	var cellsInRow: Int = 0
	var cellsInColumn: Int = 0
	
	private var screenWidth: Float = 0
	private var screenHeight: Float = 0
	
	private var indicesByCellPosition = [Vector2i: [EntityIndex]]()
	
	init(screenWidth: Float, screenHeight: Float, cellWidth: Int, cellHeight: Int) {
		self.reset(screenWidth: screenWidth, screenHeight: screenHeight, cellWidth: cellWidth, cellHeight: cellHeight)
	}

	func add(index: EntityIndex, position: Vector2) {
		let cellX = Int(floor(position.x / Float(cellWidth)))
		let cellY = Int(floor(position.y / Float(cellHeight)))
		let cellPosition = Vector2i(x: cellX, y: cellY)
		self.indicesByCellPosition[cellPosition, default: []].append(index)
	}
	
	func reset(screenWidth: Float, screenHeight: Float, cellWidth: Int, cellHeight: Int) {
		self.screenWidth = screenWidth
		self.screenHeight = screenHeight
		self.cellWidth = cellWidth
		self.cellHeight = cellHeight
		
		self.cellsInRow = Int(ceil(screenWidth / Float(cellWidth)))
		self.cellsInColumn = Int(ceil(screenHeight / Float(cellHeight)))
	}
	
	func clear() {
		self.indicesByCellPosition.removeAll(keepingCapacity: true)
	}
	
	func findNeighbours(position: Vector2, result: inout [EntityIndex]) {
		let cellX = Int(floor(position.x / Float(cellWidth)))
		let cellY = Int(floor(position.y / Float(cellHeight)))
		
		let vRange = -1...1
		let hRange = -1...1
		result.removeAll(keepingCapacity: true)
		for x in hRange {
			for y in vRange {
				var xPos = cellX + x
				var yPos = cellY + y
				
				if xPos >= cellsInRow {
					xPos = xPos - cellsInRow
				}
				if xPos < 0 {
					xPos = cellsInRow + xPos
				}
				
				if yPos >= cellsInColumn {
					yPos = yPos - cellsInColumn
				}
				if yPos < 0 {
					yPos = cellsInColumn + yPos
				}
				let cellPosition = Vector2i(x: xPos, y: yPos)
				if let found = indicesByCellPosition[cellPosition] {
					result.append(contentsOf: found)
				}
			}
		}
	}
}
