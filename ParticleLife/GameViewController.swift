import Cocoa
import MetalKit
import SwiftUI

class GameViewController: NSViewController {

    var renderer: Renderer!
    var mtkView = MTKView()

	override func viewDidLoad() {
		super.viewDidLoad()
		
		self.renderer = Renderer(view: mtkView)
		
		NSEvent.addLocalMonitorForEvents(matching: .keyUp) { event in
			let spacebarCode = 49
			guard event.keyCode == spacebarCode else { return event }
			self.renderer.reloadForces()
			return nil
		}
		
		let hostingVC = NSHostingController(rootView: MainContentView(view: mtkView, render: renderer))
		addChild(hostingVC)
		view.addSubview(hostingVC.view)

		hostingVC.view.translatesAutoresizingMaskIntoConstraints = false
		NSLayoutConstraint.activate([
			hostingVC.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
			hostingVC.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
			hostingVC.view.topAnchor.constraint(equalTo: view.topAnchor),
			hostingVC.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
		])
	}
}
