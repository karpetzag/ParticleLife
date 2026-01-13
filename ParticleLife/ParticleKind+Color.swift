extension ParticleKind: CaseIterable {
	
	public static var allCases: [ParticleKind] = [.red, .green, .blue, .white, .purple, .yellow]
	
	var color: Color {
		switch self {
			case .green:
				return Color(0.01, 1.00, 0.01, 1.0)
			case .red:
				return Color(1.00, 0.15, 0.05, 1.0)
			case .blue:
				return Color(0.20, 0.45, 1.00, 1.0)
			case .purple:
				return Color(1.00, 0.10, 0.90, 1.0)
			case .yellow:
				return Color(1.00, 0.85, 0.20, 1.0)
			case .white:
				return Color(0.85, 0.85, 0.85, 1.0)
			@unknown default:
			 return Color(1.0, 1.0, 1.0, 1.0)
		 }
	}
}
