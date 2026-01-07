//
//  GameViewController.swift
//  ParticleLife
//
//  Created by Andrey Karpets on 26.10.2025.
//

import Cocoa
import MetalKit
import SwiftUI

// Our macOS specific view controller
class GameViewController: NSViewController {

    var renderer: Renderer!
	var simulator: ParticleSimulator!
    var mtkView: MTKView!

	override func viewDidLoad() {
		super.viewDidLoad()
		
		guard let mtkView = self.view as? MTKView else {
			print("View attached to GameViewController is not an MTKView")
			return
		}
		
		// Select the device to render with.  We choose the default device
		guard let defaultDevice = MTLCreateSystemDefaultDevice() else {
			print("Metal is not supported on this device")
			return
		}
		
		mtkView.device = defaultDevice
		
		self.renderer = Renderer(view: mtkView)
		self.simulator = ParticleSimulator(renderer: self.renderer)
		
		NSEvent.addLocalMonitorForEvents(matching: .keyUp) { event in
			guard event.keyCode == 49 else { return event }
			self.renderer.reloadForces()
			return event
		}
		
//		let hostingVC = NSHostingController(rootView: SidebarView())
//		addChild(hostingVC)
//		view.addSubview(hostingVC.view)
//
//		hostingVC.view.translatesAutoresizingMaskIntoConstraints = false
//		NSLayoutConstraint.activate([
//			hostingVC.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
//			hostingVC.view.topAnchor.constraint(equalTo: view.topAnchor),
//			hostingVC.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
//			hostingVC.view.widthAnchor.constraint(equalToConstant: 250)
//		])
	}

}


struct SidebarView: View {
	var body: some View {
		ZStack {
			Rectangle()
					.fill(.ultraThinMaterial)
			ControlPanelView()
		}

		.frame(maxWidth: .infinity, maxHeight: .infinity)
	}
}

struct ControlPanelView: View {
	@State private var slider1: Double = 0.5
	@State private var slider2: Double = 25
	@State private var slider3: Double = 75

	var body: some View {
		VStack(alignment: .leading, spacing: 20) {

			sliderSection(
				title: "Intensity",
				value: $slider1,
				range: 0...1,
				minLabel: "0",
				maxLabel: "1"
			)

			sliderSection(
				title: "Speed",
				value: $slider2,
				range: 0...100,
				minLabel: "0",
				maxLabel: "100"
			)

			sliderSection(
				title: "Size",
				value: $slider3,
				range: 0...200,
				minLabel: "0",
				maxLabel: "200"
			)

			Divider()

			HStack(spacing: 12) {
				Button("Apply") {
					print("Apply pressed")
				}
				.keyboardShortcut(.defaultAction)

				Button("Reset") {
					slider1 = 0.5
					slider2 = 25
					slider3 = 75
				}
			}
		}
		.padding(20)
		.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
	}

	// MARK: - Slider Section

	private func sliderSection(
		title: String,
		value: Binding<Double>,
		range: ClosedRange<Double>,
		minLabel: String,
		maxLabel: String
	) -> some View {
		VStack(alignment: .leading, spacing: 6) {
			Text(title)
				.font(.headline)

			HStack {
				Text(minLabel)
					.font(.caption)
					.frame(width: 30, alignment: .leading)

				Slider(value: value, in: range)

				Text(maxLabel)
					.font(.caption)
					.frame(width: 40, alignment: .trailing)
			}
		}
	}
}
