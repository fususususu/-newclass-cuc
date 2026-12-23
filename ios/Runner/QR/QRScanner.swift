import AVFoundation
import UIKit

final class QRScanner: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
    private let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "newclass.qr.camera", qos: .userInitiated)
    private lazy var preview = AVCaptureVideoPreviewLayer(session: session)
    private let prompt: String
    private var completion: ((Result<String?, QRFailure>) -> Void)?

    init(label: String, completion: @escaping (Result<String?, QRFailure>) -> Void) {
        prompt = "请将\(label)二维码完整放入画面"
        self.completion = completion
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .fullScreen
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var preferredStatusBarStyle: UIStatusBarStyle { .lightContent }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        preview.videoGravity = .resizeAspectFill
        view.layer.addSublayer(preview)
        let instruction = UILabel()
        instruction.text = prompt
        instruction.font = .preferredFont(forTextStyle: .body)
        instruction.numberOfLines = 0
        instruction.textAlignment = .center
        instruction.textColor = .white
        instruction.backgroundColor = UIColor.black.withAlphaComponent(0.65)
        let cancel = UIButton(type: .system)
        cancel.configuration = .filled()
        cancel.setTitle("取消", for: .normal)
        cancel.addTarget(self, action: #selector(cancelled), for: .touchUpInside)
        for item in [instruction, cancel] {
            item.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(item)
        }
        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            instruction.topAnchor.constraint(equalTo: safe.topAnchor, constant: 16),
            instruction.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 16),
            instruction.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -16),
            instruction.heightAnchor.constraint(greaterThanOrEqualToConstant: 52),
            cancel.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
            cancel.bottomAnchor.constraint(equalTo: safe.bottomAnchor, constant: -20),
            cancel.widthAnchor.constraint(greaterThanOrEqualToConstant: 120),
            cancel.heightAnchor.constraint(greaterThanOrEqualToConstant: 48)
        ])
        NotificationCenter.default.addObserver(self, selector: #selector(cameraFailed),
            name: AVCaptureSession.runtimeErrorNotification, object: session)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        preview.frame = view.bounds
        if let orientation = view.window?.windowScene?.interfaceOrientation,
           let videoOrientation = AVCaptureVideoOrientation(rawValue: orientation.rawValue),
           let connection = preview.connection, connection.isVideoOrientationSupported {
            connection.videoOrientation = videoOrientation
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: start()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                DispatchQueue.main.async {
                    if granted { self?.start() } else { self?.finish(.failure(.camera)) }
                }
            }
        default: finish(.failure(.camera))
        }
    }

    private func start() {
        guard completion != nil else { return }
        queue.async { [weak self] in
            guard let self = self else { return }
            let session = self.session
            if session.inputs.isEmpty {
                let output = AVCaptureMetadataOutput()
                guard let camera = AVCaptureDevice.default(for: .video),
                      let input = try? AVCaptureDeviceInput(device: camera),
                      session.canAddInput(input) else { self.cameraFailed(); return }
                session.addInput(input)
                guard session.canAddOutput(output) else { self.cameraFailed(); return }
                session.addOutput(output)
                guard output.availableMetadataObjectTypes.contains(.qr) else { self.cameraFailed(); return }
                output.setMetadataObjectsDelegate(self, queue: .main)
                output.metadataObjectTypes = [.qr]
            }
            session.startRunning()
            if !session.isRunning { self.cameraFailed() }
            DispatchQueue.main.async { self.view.setNeedsLayout() }
        }
    }

    @objc private func cameraFailed(_ notification: Notification? = nil) {
        DispatchQueue.main.async { [weak self] in self?.finish(.failure(.camera)) }
    }

    @objc private func cancelled() { finish(.success(nil)) }

    func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput metadataObjects: [AVMetadataObject],
                        from connection: AVCaptureConnection) {
        guard let qr = metadataObjects.first as? AVMetadataMachineReadableCodeObject,
              let text = qr.stringValue else { return }
        finish(.success(text))
    }

    private func finish(_ result: Result<String?, QRFailure>) {
        guard let completion = completion else { return }
        self.completion = nil
        queue.async { [session] in session.stopRunning() }
        dismiss(animated: true) { completion(result) }
    }
}
