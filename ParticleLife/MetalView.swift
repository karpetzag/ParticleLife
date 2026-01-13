import MetalKit
import SwiftUI

struct MainContentView: View {
	
	private let view: MTKView
	private let render: Renderer
	
	init(view: MTKView, render: Renderer) {
		self.view = view
		self.render = render
	}
	
	var body: some View {
		HStack {
			SimulationControlPanel(render: render)
				.frame(minWidth: 200, idealWidth: 250, maxWidth: 300)
			MetalView(view: self.view)
		}
	}
}

struct SettingsSidebarView: View {
	@State private var someToggle = true
	@State private var sliderValue: Double = 0.5

	var body: some View {
		Form {
			Section("Rendering") {
				Toggle("Enable Effect", isOn: $someToggle)
				Slider(value: $sliderValue, in: 0...1) {
					Text("Intensity")
				}
			}

			Section("Info") {
				Text("Metal Settings")
					.font(.footnote)
					.foregroundStyle(.secondary)
			}
		}
		.navigationTitle("Settings")
	}
}

struct MetalView: NSViewRepresentable {
	
	private let view: MTKView
	
	init(view: MTKView) {
		self.view = view
	}
	
	func makeNSView(context: Context) -> MTKView {
		view
	}

	func updateNSView(_ nsView: MTKView, context: Context) {}
}
