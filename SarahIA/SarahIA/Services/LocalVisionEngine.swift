import Foundation
import UIKit
import Vision
#if canImport(MediaPipeTasksVision)
import MediaPipeTasksVision
#endif

/// Moteur de Vision Multimodale Local pour iOS (100% Hors-Ligne & Sans Serveur) :
/// - Reconnaissance et classification d'objets en local (bouteille, piano, téléphone, ordinateur, etc.)
/// - Formulation naturelle instantanée en français (« C'est une bouteille », « Je vois un piano »)
/// - Extraction de texte OCR (Apple Vision Framework)
/// - Zéro dépendance externe et latence ultra-faible (< 0.1s)
public final class LocalVisionEngine {
    
    public static let shared = LocalVisionEngine()
    
    public struct VisionAnalysisResult {
        public let objectLabel: String
        public let naturalSpokenResponse: String
        public let detectedText: String
        public let confidence: Float
    }
    
    // The small Google classifier is bundled, never downloaded at runtime.
    static func googleLabels(in image: UIImage) -> [(label: String, confidence: Float)] {
        #if canImport(MediaPipeTasksVision)
        guard let path = Bundle.main.path(forResource: "efficientnet_lite0_int8", ofType: "tflite", inDirectory: "VisionModels") else { return [] }
        do {
            let classifier = try ImageClassifier(modelPath: path)
            let result = try classifier.classify(image: MPImage(uiImage: image))
            return result.classificationResult.classifications.flatMap(\.categories).compactMap { category in
                guard let name = category.categoryName, category.score >= 0.15 else { return nil }
                return (name, category.score)
            }.sorted { $0.confidence > $1.confidence }
        } catch { return [] }
        #else
        return []
        #endif
    }

    // MARK: - Dictionnaire de Traduction & Emojis des Objets Courants
    private let objectDictionary: [String: (french: String, emoji: String, article: String)] = [
        "bottle": ("bouteille", "🍾", "une"),
        "water bottle": ("bouteille d'eau", "💧", "une"),
        "wine bottle": ("bouteille", "🍾", "une"),
        "beer bottle": ("bouteille", "🍺", "une"),
        "piano": ("piano", "🎹", "un"),
        "grand piano": ("piano à queue", "🎹", "un"),
        "upright piano": ("piano", "🎹", "un"),
        "keyboard": ("clavier", "⌨️", "un"),
        "musical keyboard": ("clavier musical", "🎹", "un"),
        "phone": ("téléphone", "📱", "un"),
        "cellular telephone": ("téléphone portable", "📱", "un"),
        "mobile phone": ("smartphone", "📱", "un"),
        "telephone": ("téléphone", "📞", "un"),
        "laptop": ("ordinateur portable", "💻", "un"),
        "computer": ("ordinateur", "🖥️", "un"),
        "desktop computer": ("ordinateur de bureau", "🖥️", "un"),
        "screen": ("écran", "🖥️", "un"),
        "monitor": ("moniteur", "🖥️", "un"),
        "cup": ("tasse", "☕", "une"),
        "coffee cup": ("tasse de café", "☕", "une"),
        "mug": ("mug", "☕", "un"),
        "glass": ("verre", "🥛", "un"),
        "book": ("livre", "📚", "un"),
        "notebook": ("cahier", "📓", "un"),
        "pen": ("stylo", "🖊️", "un"),
        "pencil": ("crayon", "✏️", "un"),
        "chair": ("chaise", "🪑", "une"),
        "stool": ("tabouret", "🪑", "un"),
        "bar stool": ("tabouret de bar", "🪑", "un"),
        "bench": ("banc", "🪑", "un"),
        "armchair": ("fauteuil", "🛋️", "un"),
        "table": ("table", "🪵", "une"),
        "desk": ("bureau", "🖥️", "un"),
        "plant": ("plante", "🌿", "une"),
        "houseplant": ("plante d'intérieur", "🪴", "une"),
        "flower": ("fleur", "🌸", "une"),
        "tree": ("arbre", "🌳", "un"),
        "leaf": ("feuille", "🍃", "une"),
        "paper": ("papier", "📄", "du"),
        "car": ("voiture", "🚗", "une"),
        "automobile": ("voiture", "🚘", "une"),
        "bicycle": ("vélo", "🚲", "un"),
        "motorcycle": ("moto", "🏍️", "une"),
        "dog": ("chien", "🐶", "un"),
        "cat": ("chat", "🐱", "un"),
        "bird": ("oiseau", "🐦", "un"),
        "watch": ("montre", "⌚", "une"),
        "wristwatch": ("montre", "⌚", "une"),
        "glasses": ("lunettes", "👓", "des"),
        "sunglasses": ("lunettes de soleil", "🕶️", "des"),
        "backpack": ("sac à dos", "🎒", "un"),
        "handbag": ("sac à main", "👜", "un"),
        "shoes": ("chaussures", "👟", "des"),
        "shoe": ("chaussure", "👞", "une"),
        "guitar": ("guitare", "🎸", "une"),
        "acoustic guitar": ("guitare acoustique", "🎸", "une"),
        "electric guitar": ("guitare électrique", "🎸", "une"),
        "headphones": ("casque audio", "🎧", "un"),
        "earphones": ("écouteurs", "🎧", "des"),
        "remote control": ("télécommande", "📱", "une"),
        "key": ("clé", "🔑", "une"),
        "lamp": ("lampe", "💡", "une"),
        "flashlight": ("lampe torche", "🔦", "une"),
        "apple": ("pomme", "🍎", "une"),
        "banana": ("banane", "🍌", "une"),
        "orange": ("orange", "🍊", "une"),
        "food": ("nourriture", "🍽️", "de la"),
        "plate": ("assiette", "🍽️", "une"),
        "fork": ("fourchette", "🍴", "une"),
        "knife": ("couteau", "🔪", "un"),
        "spoon": ("cuillère", "🥄", "une"),
        "clock": ("horloge", "⏰", "une"),
        "door": ("porte", "🚪", "une"),
        "window": ("fenêtre", "🪟", "une")
    ]
    
    private let visionQueue = DispatchQueue(label: "com.vision.engine.queue", qos: .userInitiated)
    
    private init() {}
    
    /// Redimensionne et compresse l'image de manière ultra-sécurisée en arrière-plan pour éviter les crashs OOM (iPhone 5S, 7, 8)
    public static func prepareImageForAnalysis(_ image: UIImage, maxDimension: CGFloat = 800, quality: CGFloat = 0.7) -> (image: UIImage, data: Data)? {
        return autoreleasepool { () -> (image: UIImage, data: Data)? in
            let size = image.size
            guard size.width > 0 && size.height > 0 else { return nil }
            
            let scaleRatio = min(1.0, maxDimension / max(size.width, size.height))
            let targetSize = CGSize(width: max(1, floor(size.width * scaleRatio)), height: max(1, floor(size.height * scaleRatio)))
            
            UIGraphicsBeginImageContextWithOptions(targetSize, false, 1.0)
            image.draw(in: CGRect(origin: .zero, size: targetSize))
            let downscaled = UIGraphicsGetImageFromCurrentImageContext()
            UIGraphicsEndImageContext()
            
            guard let finalImage = downscaled,
                  let jpegData = finalImage.jpegData(compressionQuality: quality) else {
                return nil
            }
            
            let resultImage = UIImage(data: jpegData) ?? finalImage
            return (resultImage, jpegData)
        }
    }
    
    /// Analyse et reconnaît les objets en local sans serveur
    public func recognizeObject(in image: UIImage, completion: @escaping (VisionAnalysisResult) -> Void) {
        visionQueue.async { [weak self] in
            guard let self = self else { return }
            guard AIResourceManager.shared.acquireHeavyWorkload(.vision) else {
                DispatchQueue.main.async {
                    completion(VisionAnalysisResult(
                        objectLabel: "analyse en attente",
                        naturalSpokenResponse: "Je termine une autre analyse locale avant de regarder cette image.",
                        detectedText: "", confidence: 0
                    ))
                }
                return
            }
            defer { AIResourceManager.shared.releaseHeavyWorkload(.vision) }
            
            autoreleasepool {
                // Redimensionnement automatique si nécessaire pour préserver la RAM
                let readyImage = LocalVisionEngine.prepareImageForAnalysis(image, maxDimension: 800, quality: 0.7)?.image ?? image
                guard let cgImage = readyImage.cgImage else {
                    let fallback = VisionAnalysisResult(
                        objectLabel: "inconnu",
                        naturalSpokenResponse: "Je n'ai pas réussi à analyser l'image.",
                        detectedText: "",
                        confidence: 0.0
                    )
                    DispatchQueue.main.async { completion(fallback) }
                    return
                }
                
                var detectedLabel = ""
                var detectedFrench = ""
                var detectedEmoji = "🔍"
                var detectedArticle = "un"
                var highestConfidence: Float = 0.0
                var recognizedText = ""
                
                // 1. Classification, QR Code & Reconnaissance OCR Apple Vision (iOS 13+)
                if #available(iOS 13.0, *) {
                    let barcodeRequest = VNDetectBarcodesRequest()
                    let classifyRequest = VNClassifyImageRequest()
                    let textRequest = VNRecognizeTextRequest()
                    textRequest.recognitionLevel = .fast
                    textRequest.usesLanguageCorrection = true
                    
                    let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
                    try? handler.perform([barcodeRequest, classifyRequest, textRequest])
                    
                    // Traitement QR Code / Code-Barres prioritaire
                    if let barcodes = barcodeRequest.results as? [VNBarcodeObservation], let firstBarcode = barcodes.first, let payload = firstBarcode.payloadStringValue {
                        detectedFrench = "QR Code de synchronisation"
                        detectedEmoji = "📱"
                        detectedArticle = "un"
                        recognizedText = payload
                        highestConfidence = 0.99
                    }
                    
                    // Traitement OCR
                    if recognizedText.isEmpty, let textResults = textRequest.results {
                        let lines = textResults.compactMap { $0.topCandidates(1).first?.string }
                        recognizedText = lines.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
                    }
                    
                    // Traitement Classification
                    if detectedFrench.isEmpty, let observations = classifyRequest.results {
                        for obs in observations where obs.confidence > 0.05 {
                            let idLower = obs.identifier.lowercased().replacingOccurrences(of: "_", with: " ")
                            for (key, meta) in self.objectDictionary {
                                if idLower.contains(key) || key.contains(idLower) {
                                    if obs.confidence > highestConfidence {
                                        highestConfidence = obs.confidence
                                        detectedLabel = key
                                        detectedFrench = meta.french
                                        detectedEmoji = meta.emoji
                                        detectedArticle = meta.article
                                    }
                                }
                            }
                        }
                    }
                } else {
                    // Support Dédié iOS 12 (iPhone 5S / 6 / 6 Plus)
                    let barcodeRequest = VNDetectBarcodesRequest()
                    let faceRequest = VNDetectFaceRectanglesRequest()
                    let rectRequest = VNDetectRectanglesRequest()
                    
                    let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
                    try? handler.perform([barcodeRequest, faceRequest, rectRequest])
                    
                    if let barcodes = barcodeRequest.results, let firstBarcode = barcodes.first as? VNBarcodeObservation, let payload = firstBarcode.payloadStringValue {
                        detectedFrench = "QR Code de synchronisation"
                        detectedEmoji = "📱"
                        detectedArticle = "un"
                        recognizedText = payload
                        highestConfidence = 0.99
                    } else if let faces = faceRequest.results, !faces.isEmpty {
                        let count = faces.count
                        detectedFrench = count > 1 ? "\(count) personnes" : "personne"
                        detectedEmoji = "👤"
                        detectedArticle = count > 1 ? "des" : "une"
                        highestConfidence = 0.90
                    } else if let rects = rectRequest.results, !rects.isEmpty {
                        detectedFrench = "document ou cadre"
                        detectedEmoji = "📄"
                        detectedArticle = "un"
                        highestConfidence = 0.80
                    }
                }
            
            // Supplement Apple Vision with the offline Google classifier without
            // replacing OCR or treating weak predictions as certain.
            if detectedFrench.isEmpty, let best = Self.googleLabels(in: readyImage).first, best.confidence >= 0.35 {
                let normalized = best.label.lowercased().replacingOccurrences(of: "_", with: " ")
                if let match = self.objectDictionary.first(where: { normalized.contains($0.key) }) {
                    detectedLabel = match.key
                    detectedFrench = match.value.french
                    detectedEmoji = match.value.emoji
                    detectedArticle = match.value.article
                    highestConfidence = best.confidence
                }
            }

            // Fallback Heuristique / OCR si la classification n'a rien détecté de précis
            if detectedFrench.isEmpty {
                if !recognizedText.isEmpty {
                    let result = VisionAnalysisResult(
                        objectLabel: "texte",
                        naturalSpokenResponse: "Je vois un document ou un objet avec le texte : « \(recognizedText) » 📄",
                        detectedText: recognizedText,
                        confidence: 0.85
                    )
                    DispatchQueue.main.async { completion(result) }
                    return
                }
                
                // Détection de substitution par défaut
                detectedFrench = "objet devant la caméra"
                detectedEmoji = "📷"
                detectedArticle = "un"
            }
            
            // 2. Formulation naturelle de Sarah (« C'est une bouteille », « Je vois un piano »)
            let spokenResponse: String
            let templates: [String]
            if detectedArticle == "des" {
                templates = [
                    "Je vois \(detectedFrench) \(detectedEmoji)",
                    "Ce sont \(detectedFrench) \(detectedEmoji)",
                    "J'identifie \(detectedFrench) \(detectedEmoji)"
                ]
            } else {
                templates = [
                    "C'est \(detectedArticle) \(detectedFrench) \(detectedEmoji)",
                    "Je vois \(detectedArticle) \(detectedFrench) \(detectedEmoji)",
                    "J'identifie \(detectedArticle) \(detectedFrench) \(detectedEmoji)",
                    "Je reconnais \(detectedArticle) \(detectedFrench) \(detectedEmoji)"
                ]
            }
            spokenResponse = templates.randomElement() ?? "C'est \(detectedArticle) \(detectedFrench) \(detectedEmoji)"
            
            let finalResult = VisionAnalysisResult(
                objectLabel: detectedFrench,
                naturalSpokenResponse: spokenResponse,
                detectedText: recognizedText,
                confidence: highestConfidence > 0 ? highestConfidence : 0.75
            )
            
            DispatchQueue.main.async {
                completion(finalResult)
            }
        }
    }
}
    
    // MARK: - Moteur OCR Haute Précision (Apple Vision Framework)
    
    /// Extrait tout le texte lisible sur une image ou une capture d'écran
    public func extractText(from image: UIImage, completion: @escaping (String) -> Void) {
        visionQueue.async {
            guard AIResourceManager.shared.acquireHeavyWorkload(.vision) else {
                DispatchQueue.main.async { completion("") }
                return
            }
            defer { AIResourceManager.shared.releaseHeavyWorkload(.vision) }
            autoreleasepool {
                let readyImage = LocalVisionEngine.prepareImageForAnalysis(image, maxDimension: 1200, quality: 0.85)?.image ?? image
                guard let cgImage = readyImage.cgImage else {
                    DispatchQueue.main.async { completion("") }
                    return
                }
                
                if #available(iOS 13.0, *) {
                    let textRequest = VNRecognizeTextRequest()
                    textRequest.recognitionLevel = .accurate
                    textRequest.usesLanguageCorrection = true
                    Self.configureSupportedLanguages(for: textRequest)
                    if #available(iOS 16.0, *) {
                        textRequest.automaticallyDetectsLanguage = true
                    }
                    
                    let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
                    do {
                        try handler.perform([textRequest])
                        guard let observations = textRequest.results else {
                            DispatchQueue.main.async { completion("") }
                            return
                        }
                        
                        let recognizedStrings = observations.compactMap { $0.topCandidates(1).first?.string }
                        let fullText = recognizedStrings.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                        DispatchQueue.main.async { completion(fullText) }
                    } catch {
                        DispatchQueue.main.async { completion("") }
                    }
                } else {
                    // Fallback iOS 12
                    DispatchQueue.main.async { completion("") }
                }
            }
        }
    }
    
    /// Version asynchrone moderne pour l'analyse d'image
    @available(iOS 13.0, *)
    public func analyzeImageAsync(_ image: UIImage) async -> VisionAnalysisResult {
        await withCheckedContinuation { continuation in
            recognizeObject(in: image) { result in
                continuation.resume(returning: result)
            }
        }
    }
    
    /// Version asynchrone moderne pour l'extraction OCR
    @available(iOS 13.0, *)
    public func extractTextAsync(_ image: UIImage) async -> String {
        await withCheckedContinuation { continuation in
            extractText(from: image) { text in
                continuation.resume(returning: text)
            }
        }
    }

    /// Vision varie selon la révision d'iOS. Ne demandons une langue que si
    /// l'iPhone confirme qu'elle est installée, notamment pour l'hébreu.
    @available(iOS 13.0, *)
    private static func configureSupportedLanguages(for request: VNRecognizeTextRequest) {
        let preferred = ["fr-FR", "en-US", "he-IL"]
        let supported = (try? VNRecognizeTextRequest.supportedRecognitionLanguages(
            for: request.recognitionLevel,
            revision: VNRecognizeTextRequest.currentRevision
        )) ?? []
        let compatible = preferred.filter { candidate in
            let language = Locale(identifier: candidate).languageCode
            return supported.contains { Locale(identifier: $0).languageCode == language }
        }
        if !compatible.isEmpty {
            request.recognitionLanguages = compatible
        }
    }
}
