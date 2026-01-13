import SwiftUI

struct SimulationParamsUI {
	var friction: Float = 0.99
	
	var glowSize: Float = 6.0
	var useGlow: Bool = true
	var exposure: Float = 1.0
		
	var pressureRadius: Float = 64
	var pressureLimit: Float = 50
	var pressureStrength: Float = 0
	
	var particleRadius: Float = 2
	
	var isPaused = false
}

struct SimulationControlPanel: View {

	@State private var params: SimulationParamsUI
	
	private let render: Renderer
	
	init(render: Renderer) {
		self.render = render
		var p = SimulationParamsUI()
		p.pressureStrength = render.simulationSettings.pressureStrength
		p.pressureLimit = render.simulationSettings.pressureLimit
		p.pressureRadius = render.simulationSettings.pressureRadius
		p.particleRadius = render.simulationSettings.particleRadius
		p.friction = render.simulationSettings.friction
		p.useGlow = render.simulationSettings.isGlowEnabled
		p.glowSize = render.simulationSettings.glowSize
		p.isPaused = render.simulationSettings.isPaused

		self.params = p
	}

	var body: some View {
		ScrollView {
			VStack(alignment: .leading, spacing: 20) {
				forceSection
					.onChange(of: params.friction) { oldValue, newValue in
						self.render.simulationSettings.friction = newValue
					}
				renderingSection
					.onChange(of: params.particleRadius) { oldValue, newValue in
						self.render.simulationSettings.particleRadius = newValue
					}
					.onChange(of: params.useGlow) { oldValue, newValue in
						self.render.simulationSettings.isGlowEnabled = newValue
					}
					.onChange(of: params.glowSize) { oldValue, newValue in
						self.render.simulationSettings.glowSize = newValue
					}
				pressureSection
					.onChange(of: params.pressureStrength) { oldValue, newValue in
						self.render.simulationSettings.pressureStrength = newValue
					}
					.onChange(of: params.pressureLimit) { oldValue, newValue in
						self.render.simulationSettings.pressureLimit = newValue
					}
					.onChange(of: params.pressureRadius) { oldValue, newValue in
						self.render.simulationSettings.pressureRadius = newValue
					}
				controlButtons
					.onChange(of: params.isPaused) { oldValue, newValue in
						self.render.simulationSettings.isPaused = newValue
					}
			}
			.padding()
		}
		.frame(minWidth: 300)
	}
}


extension SimulationControlPanel {

	var forceSection: some View {
		GroupBox(label: Text("Forces")) {
			VStack(alignment: .leading, spacing: 12) {
				slider("Friction",
					   value: $params.friction,
					   range: 0.70...1.0)
			}
		}
	}

	func slider(_ title: String,
				value: Binding<Float>,
				range: ClosedRange<Float>) -> some View {
		VStack(alignment: .leading) {
			Text("\(title): \(value.wrappedValue, specifier: "%.2f")")
			Slider(value: value, in: range)
		}
	}
}


extension SimulationControlPanel {

	var controlButtons: some View {
		HStack(spacing: 16) {

			Button(params.isPaused ? "Resume" : "Pause") {
				params.isPaused.toggle()
			}
			.buttonStyle(.borderedProminent)

			Button("Reset Simulation") {
				resetSimulation()
			}
			.buttonStyle(.bordered)
		}
		.padding(.top)
	}

	func resetSimulation() {
		render.reloadForces()
	}
}

extension SimulationControlPanel {

	var renderingSection: some View {
		GroupBox(label: Text("Rendering")) {
			VStack(alignment: .leading, spacing: 12) {

				Toggle("Enable Glow", isOn: $params.useGlow)

				if params.useGlow {
					VStack(alignment: .leading) {
						Text("Glow size: \(params.glowSize, specifier: "%.1f")")
						Slider(value: $params.glowSize, in: 1...12)
					}
				}
				
				VStack(alignment: .leading) {
					Text("Particle radius: \(params.particleRadius, specifier: "%.1f")")
					Slider(value: $params.particleRadius, in: 1...5)
				}
			}
		}
	}
}

extension SimulationControlPanel {

	var pressureSection: some View {
		GroupBox(label: Text("Pressure Parameters")) {
			VStack(alignment: .leading, spacing: 12) {

				pressureSlider(
					"Pressure Radius",
					value: $params.pressureRadius,
					range: 10...500,
					unit: "px"
				)

				pressureSlider(
					"Pressure Limit",
					value: $params.pressureLimit,
					range: 0...500,
					unit: ""
				)

				pressureSlider(
					"Pressure Strength",
					value: $params.pressureStrength,
					range: 0...20,
					unit: ""
				)
			}
		}
	}

	func pressureSlider(
		_ title: String,
		value: Binding<Float>,
		range: ClosedRange<Float>,
		unit: String
	) -> some View {
		VStack(alignment: .leading) {
			Text("\(title): \(value.wrappedValue, specifier: "%.1f") \(unit)")
			Slider(value: value, in: range)
		}
	}
}
