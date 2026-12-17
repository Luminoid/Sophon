//
//  ImageInputViewController.swift
//  SophonExample
//
//  An image and a question in, plain text out. The client in use resizes and
//  JPEG-encodes the image (encodeImages), and the resulting parts go ahead of
//  the question in one user message. The page opens with a drawn sample, so
//  it works before any photo is picked; PHPickerViewController runs out of
//  process, so picking one needs no photo library permission. A picked photo
//  is decoded straight to the size the encoder sends, off the main actor.
//

import ImageIO
import PhotosUI
import SophonCore
import UIKit
import UniformTypeIdentifiers

final class ImageInputViewController: ExampleGenerationPageViewController, PHPickerViewControllerDelegate {
    // MARK: - Constants

    private static let previewHeight: CGFloat = 200
    private static let sampleSize = CGSize(width: 600, height: 400)
    private static let sampleDescription = "a red circle and a blue square on white"

    // MARK: - Properties

    /// What Ask sends, and what the preview shows. A picked photo replaces it
    /// only once it has loaded.
    private var image = ImageInputViewController.makeSampleImage()
    private var loadTask: Task<Void, Never>?
    private var generateTask: Task<Void, Never>?
    /// True while a request is out; the Ask button shows its spinner.
    private var isAsking = false
    /// True while a picked photo loads; Ask waits, so it never sends the previous image.
    private var isLoadingPhoto = false

    private lazy var imageView: UIImageView = {
        let imageView = UIImageView(image: image)
        imageView.contentMode = .scaleAspectFit
        imageView.backgroundColor = .secondarySystemBackground
        imageView.layer.cornerRadius = ExampleControls.cornerRadius
        imageView.clipsToBounds = true
        imageView.isAccessibilityElement = true
        imageView.accessibilityLabel = "Image to ask about"
        imageView.accessibilityValue = "Sample: \(Self.sampleDescription)"
        imageView.heightAnchor.constraint(equalToConstant: Self.previewHeight).isActive = true
        return imageView
    }()

    private lazy var loadingIndicator: UIActivityIndicatorView = {
        let indicator = UIActivityIndicatorView(style: .medium)
        indicator.hidesWhenStopped = true
        return indicator
    }()

    /// "Loading photo…" while a pick loads, the reason when it failed; hidden otherwise.
    private lazy var photoStatusLabel: UILabel = {
        let label = ExampleControls.makeFootnoteLabel()
        label.isHidden = true
        return label
    }()

    private lazy var questionField: UITextField = {
        let field = ExampleControls.makeTextField(placeholder: "Question about the image")
        field.returnKeyType = .send
        field.text = "Which shapes and colors do you see?"
        field.addAction(UIAction { [weak self] _ in self?.ask() }, for: .editingDidEndOnExit)
        return field
    }()

    private lazy var askButton = ExampleControls.makeActionButton("Ask") { [weak self] in self?.ask() }

    override var primaryActionTitle: String? { "Ask" }
    override var resultAccessibilityLabel: String { "Answer" }

    /// Command-O picks a photo, next to the page's Command-Return.
    override var keyCommands: [UIKeyCommand]? {
        let choose = UIKeyCommand(input: "o", modifierFlags: .command, action: #selector(choosePhotoFromKeyboard))
        choose.discoverabilityTitle = "Choose a Photo"
        return (super.keyCommands ?? []) + [choose]
    }

    // MARK: - Init

    deinit {
        loadTask?.cancel()
        generateTask?.cancel()
    }

    // MARK: - Lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()

        addModelPickerSection()

        addSectionHeader("Image")
        stackView.addArrangedSubview(imageView)
        imageView.addSubview(loadingIndicator)
        loadingIndicator.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            loadingIndicator.centerXAnchor.constraint(equalTo: imageView.centerXAnchor),
            loadingIndicator.centerYAnchor.constraint(equalTo: imageView.centerYAnchor),
        ])
        stackView.addArrangedSubview(photoStatusLabel)
        stackView.addArrangedSubview(ExampleControls.makeSecondaryButton("Choose a photo") { [weak self] in self?.choosePhoto() })

        addSectionHeader("Question")
        stackView.addArrangedSubview(questionField)
        stackView.addArrangedSubview(askButton)

        addSectionHeader("Answer")
        stackView.addArrangedSubview(resultTextView)
        addFootnote(
            "encodeImages caps the image at \(Int(LLMImageEncoder.maxImageDimension)) pixels on its long edge and encodes it as JPEG off the main thread; "
                + "the parts it returns go before the text part of the message. "
                + "The sample shows \(Self.sampleDescription), so a careful answer names both shapes and both colors. "
                + "The catalog says which presets take images, and the page asks only those."
        )
    }

    // MARK: - Actions

    override func performPrimaryAction() {
        ask()
    }

    @objc private func choosePhotoFromKeyboard() {
        choosePhoto()
    }

    private func choosePhoto() {
        // The default configuration hands over copies of what the user picks
        // and never touches the library itself, so it needs no permission.
        var configuration = PHPickerConfiguration()
        configuration.filter = .images
        configuration.selectionLimit = 1
        let picker = PHPickerViewController(configuration: configuration)
        picker.delegate = self
        present(picker, animated: true)
    }

    private func ask() {
        // The answer sits under the keyboard.
        dismissKeyboard()
        // Return in the field and Command-Return get here with the button disabled.
        guard !isLoadingPhoto else {
            announce("The photo is still loading.")
            return
        }
        let question = (questionField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty else {
            showResult("Enter a question about the image.")
            return
        }
        guard let provider = readyProvider() else { return }
        guard provider.currentModelAcceptsImages() else {
            showResult("\(provider.currentModelName()) takes no images, according to the catalog. Pick another model above.")
            return
        }
        generateTask?.cancel()
        isAsking = true
        updateAskButton()
        resultTextView.text = nil
        let image = image
        let started = ContinuousClock.now
        ExampleLog.info("Image Input: asking \(provider.title) (\(provider.logModelID)) about a \(Self.pixelSize(of: image)) image")
        // A cancelled task must not touch UI afterwards: a newer question owns
        // the result view and button by then.
        generateTask = Task { [weak self] in
            do {
                let parts = try await provider.encodeImages([image])
                try Task.checkCancellation()
                // Media parts first: the model reads the question with the image already in view.
                let message = LLMMessage(parts: parts + [.text(question)], role: .user)
                let answer = try await provider.client.generateText(label: "exampleImage", contents: [message])
                guard let self, !Task.isCancelled else { return }
                // Read after the call: a retired model falls back to another one within it.
                let modelID = provider.client.currentModelID
                ExampleLog.info("Image Input: \(provider.title) answered in \(ExampleLog.elapsed(since: started)), \(answer.count) characters")
                finishAsk()
                showResult("\(provider.title) (\(modelID)): \(answer)")
            } catch {
                guard let self, !Task.isCancelled else { return }
                finishAsk()
                // A cancellation is the caller's doing, never a failure to show.
                guard !(error is CancellationError) else { return }
                ExampleLog.error("Image Input: \(provider.title) failed", error: error)
                showResult("Error: \(describe(error, from: provider))", isError: true)
            }
        }
    }

    // MARK: - UI Updates

    private func finishAsk() {
        isAsking = false
        updateAskButton()
        reloadModelPicker()
    }

    /// The spinner follows the request; the button also waits for a photo that is still loading.
    private func updateAskButton() {
        askButton.configuration?.showsActivityIndicator = isAsking
        askButton.isEnabled = !isAsking && !isLoadingPhoto
    }

    /// The preview empties and a spinner turns while a pick loads.
    private func showPhotoLoading() {
        isLoadingPhoto = true
        updateAskButton()
        imageView.image = nil
        imageView.accessibilityValue = "Loading photo"
        loadingIndicator.startAnimating()
        showPhotoStatus("Loading photo…")
    }

    private func show(_ picked: UIImage) {
        isLoadingPhoto = false
        updateAskButton()
        loadingIndicator.stopAnimating()
        image = picked
        imageView.image = picked
        imageView.accessibilityValue = "Picked photo"
        showPhotoStatus(nil)
        announce("Photo loaded.")
        ExampleLog.info("Image Input: picked a \(Self.pixelSize(of: picked)) photo")
    }

    /// The preview goes back to the image Ask still sends, and the line under it says why.
    private func showPhotoLoadFailure() {
        isLoadingPhoto = false
        updateAskButton()
        loadingIndicator.stopAnimating()
        imageView.image = image
        imageView.accessibilityValue = "Previous image"
        showPhotoStatus("The photo could not be loaded. Ask still uses the image above; choose another photo to replace it.", isError: true)
    }

    /// The line under the preview; nil hides it. VoiceOver hears a new line.
    private func showPhotoStatus(_ text: String?, isError: Bool = false) {
        photoStatusLabel.text = text
        photoStatusLabel.textColor = isError ? ExampleControls.errorTextColor : .secondaryLabel
        photoStatusLabel.isHidden = text == nil
        if let text {
            announce(text)
        }
    }

    // MARK: - Helpers

    /// Drawn at scale 1, so the image is as many pixels as its size says on every device.
    private static func makeSampleImage() -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: sampleSize, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: sampleSize))
            UIColor.red.setFill()
            context.cgContext.fillEllipse(in: CGRect(x: 60, y: 100, width: 200, height: 200))
            UIColor.blue.setFill()
            context.fill(CGRect(x: 340, y: 100, width: 200, height: 200))
        }
    }

    /// "W x H" in pixels: `UIImage.size` is in points.
    private static func pixelSize(of image: UIImage) -> String {
        "\(Int(image.size.width * image.scale)) x \(Int(image.size.height * image.scale))"
    }

    /// Starts loading the picked photo's bytes. The completion handler is
    /// created here, outside the main actor, because NSItemProvider calls it
    /// on a background queue (a closure formed on the main actor would trap
    /// its isolation check there). The bytes, not a decoded UIImage, so the
    /// decode can be capped.
    private nonisolated static func loadImageData(from itemProvider: NSItemProvider, completion: @escaping @Sendable (Result<Data, any Error>) -> Void) {
        _ = itemProvider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, error in
            if let data {
                completion(.success(data))
            } else {
                completion(.failure(error ?? CocoaError(.fileReadUnknown)))
            }
        }
    }

    /// The photo decoded at most `maxPixelSize` on its long edge, with its
    /// orientation applied, off the main actor. A 48 MP photo decoded whole
    /// is close to 200 MB, and the encoder would only shrink it again.
    @concurrent
    private nonisolated static func downsampledImage(from data: Data, maxPixelSize: CGFloat) async throws -> UIImage {
        // No cache for the source: only the thumbnail is kept.
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
        ]
        guard let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return UIImage(cgImage: thumbnail)
    }

    // MARK: - PHPickerViewControllerDelegate

    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.dismiss(animated: true)
        guard let itemProvider = results.first?.itemProvider, itemProvider.hasItemConformingToTypeIdentifier(UTType.image.identifier) else { return }
        loadTask?.cancel()
        // An answer belongs to the previous image, even if it is still in flight.
        generateTask?.cancel()
        generateTask = nil
        isAsking = false
        resultTextView.text = nil
        showPhotoLoading()
        loadTask = Task { [weak self] in
            do {
                let data = try await withCheckedThrowingContinuation { continuation in
                    Self.loadImageData(from: itemProvider) { continuation.resume(with: $0) }
                }
                try Task.checkCancellation()
                let picked = try await Self.downsampledImage(from: data, maxPixelSize: LLMImageEncoder.maxImageDimension)
                // A newer pick owns the preview and the button by then.
                guard let self, !Task.isCancelled else { return }
                show(picked)
            } catch {
                guard let self, !Task.isCancelled else { return }
                ExampleLog.error("Image Input: the picked photo could not be loaded", error: error)
                showPhotoLoadFailure()
            }
        }
    }
}
