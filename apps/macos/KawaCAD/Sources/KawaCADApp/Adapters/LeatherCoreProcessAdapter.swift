import Foundation
import KawaCADOutput

final class LeatherDocumentSession {
  private let process: Process
  private let inputWriter: FileHandle
  private let outputReader: FileHandle
  private let stderrReader: FileHandle
  private let lock = NSLock()

  fileprivate init(process: Process, inputPipe: Pipe, outputPipe: Pipe, stderrPipe: Pipe) {
    self.process = process
    self.inputWriter = inputPipe.fileHandleForWriting
    self.outputReader = outputPipe.fileHandleForReading
    self.stderrReader = stderrPipe.fileHandleForReading
  }

  deinit {
    try? inputWriter.close()
    if process.isRunning {
      process.terminate()
    }
  }

  func loadState(viewMode: CanvasViewMode) -> LeatherCoreResult<LeatherDocumentState> {
    decodeState(.documentState(viewMode: viewMode))
  }

  func previewCommand(_ payload: CoreDocumentCommand, viewMode: CanvasViewMode)
    -> LeatherCoreResult<LeatherDocumentState>
  {
    decodeState(.previewCommand(command: payload, viewMode: viewMode))
  }

  func preflightConstraint(kind: String, targets: [CoreConstraintTarget]) -> LeatherCoreResult<
    ConstraintPreflightResult
  > {
    decodeResponse(
      .preflightConstraint(kind: kind, targets: targets),
      using: LeatherCoreProcessAdapter.decodeConstraintPreflightResult)
  }

  func resolveDimensionPreview(token: String, accept: Bool, viewMode: CanvasViewMode)
    -> LeatherCoreResult<LeatherDocumentState>
  {
    decodeState(.resolveDimensionPreview(token: token, accept: accept, viewMode: viewMode))
  }

  func layerDeletionImpact(layerID: String) -> LeatherCoreResult<LayerDeletionImpact> {
    switch call(.layerDeletionImpact(layerID: layerID)) {
    case .success(let json):
      guard let data = json.data(using: .utf8),
        let result = try? JSONDecoder().decode(LayerDeletionImpact.self, from: data)
      else { return .failure("invalid layer deletion impact") }
      return .success(result)
    case .failure(let error): return .failure(error)
    }
  }

  func preflightDerivedElement(
    kind: DerivedElementPreflightKind,
    hitEntityID: String?,
    selectedEntityIDs: [String],
    clickPoint: ModelPoint?
  ) -> LeatherCoreResult<DerivedElementPreflightResult> {
    decodeJSONResponse(
      .preflightDerivedElement(
        kind: kind,
        hitEntityID: hitEntityID,
        selectedEntityIDs: selectedEntityIDs,
        clickPoint: clickPoint.map { CorePoint(xMm: $0.xMM, yMm: $0.yMM) }
      ))
  }

  func evaluateMeasurement(annotationID: String) -> LeatherCoreResult<MeasurementEvaluation> {
    decodeJSONResponse(.evaluateMeasurement(annotationID: annotationID))
  }

  func exportSelection(_ selection: CoreSelectionReference) -> LeatherCoreResult<
    SelectionClipboardExport
  > {
    decodeJSONResponse(.exportSelection(selection: selection))
  }

  func exportPartLibraryItem(partID: String) -> LeatherCoreResult<PartLibraryExport> {
    decodeJSONResponse(.exportPartLibraryItem(partID: partID))
  }

  func applyCommand(_ payload: CoreDocumentCommand, viewMode: CanvasViewMode) -> LeatherCoreResult<
    LeatherDocumentState
  > {
    decodeState(.applyCommand(command: payload, viewMode: viewMode))
  }

  func loadDocument(json documentJSON: String, viewMode: CanvasViewMode) -> LeatherCoreResult<
    LeatherDocumentState
  > {
    decodeState(.loadDocument(json: documentJSON, viewMode: viewMode))
  }

  func undo(viewMode: CanvasViewMode) -> LeatherCoreResult<LeatherDocumentState> {
    decodeState(.undo(viewMode: viewMode))
  }

  func redo(viewMode: CanvasViewMode) -> LeatherCoreResult<LeatherDocumentState> {
    decodeState(.redo(viewMode: viewMode))
  }

  func writeJSONFile(to url: URL) -> LeatherCoreResult<Void> {
    writeJSONFile(to: url, markClean: true)
  }

  func writeSnapshotFile(to url: URL) -> LeatherCoreResult<Void> {
    writeJSONFile(to: url, markClean: false)
  }

  private func writeJSONFile(to url: URL, markClean: Bool) -> LeatherCoreResult<Void> {
    switch call(.writeKawaFile(path: url.path, markClean: markClean)) {
    case .success(let json):
      guard let data = json.data(using: .utf8),
        let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
        object["written"] as? Bool == true
      else {
        return .failure("write json response was invalid")
      }
      return .success(())
    case .failure(let message):
      return .failure(message)
    }
  }

  func buildOutputDocumentModel(options: OutputBuildOptions) -> OutputResult<OutputBuildResult> {
    switch callOutput(.buildOutputDocumentModel(options: options)) {
    case .success(let json):
      do {
        return .success(try LeatherCoreProcessAdapter.decodeOutputBuildResult(json: json))
      } catch let error as OutputError {
        return .failure(error)
      } catch {
        return .failure(OutputError(error.localizedDescription))
      }
    case .failure(let error):
      return .failure(error)
    }
  }

  func renderPDF(outputDocumentModel: OutputDocumentModel) -> OutputResult<Data> {
    let outputDocumentModelJSON: String
    do {
      outputDocumentModelJSON = try LeatherCoreProcessAdapter.encodeOutputDocumentModelJSON(
        outputDocumentModel)
    } catch let error as OutputError {
      return .failure(error)
    } catch {
      return .failure(OutputError(error.localizedDescription))
    }

    switch callOutput(.renderPDF(outputDocumentModelJSON: outputDocumentModelJSON)) {
    case .success(let json):
      do {
        return .success(try LeatherCoreProcessAdapter.decodePDFData(json: json))
      } catch {
        return .failure(OutputError(error.localizedDescription))
      }
    case .failure(let error):
      return .failure(error)
    }
  }

  func renderPrint(outputDocumentModel: OutputDocumentModel) -> OutputResult<OutputPrintRenderData>
  {
    let outputDocumentModelJSON: String
    do {
      outputDocumentModelJSON = try LeatherCoreProcessAdapter.encodeOutputDocumentModelJSON(
        outputDocumentModel)
    } catch let error as OutputError {
      return .failure(error)
    } catch {
      return .failure(OutputError(error.localizedDescription))
    }

    switch callOutput(.renderPrint(outputDocumentModelJSON: outputDocumentModelJSON)) {
    case .success(let json):
      do {
        return .success(try LeatherCoreProcessAdapter.decodePrintRenderData(json: json))
      } catch let error as OutputError {
        return .failure(error)
      } catch {
        return .failure(OutputError(error.localizedDescription))
      }
    case .failure(let error):
      return .failure(error)
    }
  }

  private func decodeState(_ request: LeatherRPCRequest) -> LeatherCoreResult<LeatherDocumentState>
  {
    decodeResponse(request, using: LeatherCoreProcessAdapter.decodeDocumentState)
  }

  private func decodeJSONResponse<T: Decodable>(_ request: LeatherRPCRequest) -> LeatherCoreResult<
    T
  > {
    decodeResponse(request) { json in
      try JSONDecoder().decode(T.self, from: Data(json.utf8))
    }
  }

  private func decodeResponse<T>(
    _ request: LeatherRPCRequest, using decode: (String) throws -> T
  ) -> LeatherCoreResult<T> {
    switch call(request) {
    case .success(let json):
      do {
        return .success(try decode(json))
      } catch {
        return .failure(error.localizedDescription)
      }
    case .failure(let error):
      return .failure(error)
    }
  }

  private func call(_ request: LeatherRPCRequest) -> LeatherCoreResult<String> {
    lock.lock()
    defer { lock.unlock() }

    do {
      let data = try request.encodedData()
      guard let requestJSONString = String(data: data, encoding: .utf8) else {
        return .failure("rpc request json encoding failed")
      }
      guard process.isRunning else {
        return .failure(terminatedProcessMessage())
      }
      guard var requestData = requestJSONString.data(using: .utf8) else {
        return .failure("rpc request json encoding failed")
      }
      requestData.append(0x0A)
      try inputWriter.write(contentsOf: requestData)
      let response = try readResponseLine()
      if let failure = LeatherCoreProcessAdapter.decodeCoreFailure(json: response) {
        return .failure(failure)
      }
      return .success(response)
    } catch {
      return .failure("rpc request serialization failed: \(error.localizedDescription)")
    }
  }

  private func callOutput(_ request: LeatherRPCRequest) -> OutputResult<String> {
    switch call(request) {
    case .success(let json):
      return .success(json)
    case .failure(let message):
      return .failure(OutputError(message.localizedDescription))
    }
  }

  private func readResponseLine() throws -> String {
    while true {
      var data = Data()
      while true {
        let chunk = try outputReader.read(upToCount: 1) ?? Data()
        guard !chunk.isEmpty else {
          throw LeatherProcessAdapterError.processClosed(terminatedProcessMessage())
        }
        if chunk[chunk.startIndex] == 0x0A {
          break
        }
        data.append(chunk)
      }
      guard let response = String(data: data, encoding: .utf8) else {
        throw LeatherProcessAdapterError.processClosed(
          AppStrings.tr("core.error.response_not_utf8"))
      }
      let trimmed = response.trimmingCharacters(in: .whitespacesAndNewlines)
      if trimmed.isEmpty {
        continue
      }
      return trimmed
    }
  }

  private func terminatedProcessMessage() -> String {
    let stderr = stderrReader.readDataToEndOfFile()
    let stderrText = String(data: stderr, encoding: .utf8)?
      .trimmingCharacters(in: .whitespacesAndNewlines)
    if let stderrText, !stderrText.isEmpty {
      return stderrText
    }
    return "exit status \(process.terminationStatus)"
  }
}

enum LeatherCoreProcessAdapter {
  private static let processURLResult: LeatherCoreResult<URL> = {
    let fileManager = FileManager.default
    let environmentPath = ProcessInfo.processInfo.environment["KAWACAD_CORE_PROCESS"]

    var candidates: [String] = []

    // 1. Environment variable (highest priority)
    if let envPath = environmentPath {
      candidates.append(envPath)
    }

    // 2. App bundle paths (when running from packaged .app)
    if let executableURL = Bundle.main.executableURL?.deletingLastPathComponent() {
      candidates.append(executableURL.appendingPathComponent("kawacad-core-process").path)
    }
    let bundleURL = Bundle.main.bundleURL
    candidates.append(bundleURL.appendingPathComponent("Contents/MacOS/kawacad-core-process").path)
    candidates.append(bundleURL.appendingPathComponent("MacOS/kawacad-core-process").path)

    // 3. Development build paths (prefer debug binaries and walk parent dirs)
    let workingDirectory = fileManager.currentDirectoryPath
    let workingDirURL = URL(fileURLWithPath: workingDirectory)
    var searchBaseURLs: [URL] = [workingDirURL]
    var parentURL = workingDirURL
    for _ in 0..<4 {
      parentURL.deleteLastPathComponent()
      searchBaseURLs.append(parentURL)
    }
    for baseURL in searchBaseURLs {
      candidates.append(baseURL.appendingPathComponent("target/debug/kawacad-core-process").path)
      candidates.append(baseURL.appendingPathComponent("target/release/kawacad-core-process").path)
    }

    guard let processPath = candidates.first(where: fileManager.fileExists(atPath:)) else {
      return .failure(LeatherProcessAdapterError.processNotFound.localizedDescription)
    }
    return .success(URL(fileURLWithPath: processPath))
  }()

  static func loadVersionInfo() -> LeatherCoreStatus {
    switch runOneShot(arguments: ["--version-json"]) {
    case .success(let json):
      guard let data = json.data(using: .utf8),
        let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
        let fileFormatVersion = object["fileFormatVersion"] as? String,
        let schemaVersion = object["schemaVersion"] as? String
      else {
        return .unavailable(AppStrings.tr("core.error.invalid_version_response"))
      }
      return .connected(
        LeatherCoreVersionInfo(
          fileFormatMajor: majorVersion(from: fileFormatVersion),
          schemaMajor: majorVersion(from: schemaVersion)
        )
      )
    case .failure(let message):
      return .unavailable(message.localizedDescription)
    }
  }

  static func createDocument() -> LeatherCoreResult<LeatherDocumentSession> {
    startSession(arguments: ["--new"])
  }

  static func createDocument(fromJSON json: String) -> LeatherCoreResult<LeatherDocumentSession> {
    switch startSession(arguments: ["--new"]) {
    case .success(let session):
      switch session.loadDocument(json: json, viewMode: .editDisplay) {
      case .success:
        return .success(session)
      case .failure(let message):
        return .failure(message)
      }
    case .failure(let message):
      return .failure(message)
    }
  }

  static func readDocument(from url: URL) -> LeatherCoreResult<LeatherDocumentSession> {
    startSession(arguments: ["--read-kawa-file", url.path])
  }

  private static func startSession(arguments: [String]) -> LeatherCoreResult<LeatherDocumentSession>
  {
    switch processURLResult {
    case .failure(let message):
      return .failure(message)
    case .success(let processURL):
      let process = Process()
      let inputPipe = Pipe()
      let outputPipe = Pipe()
      let stderrPipe = Pipe()
      process.executableURL = processURL
      process.arguments = arguments
      process.standardInput = inputPipe
      process.standardOutput = outputPipe
      process.standardError = stderrPipe
      do {
        try process.run()
        return .success(
          LeatherDocumentSession(
            process: process,
            inputPipe: inputPipe,
            outputPipe: outputPipe,
            stderrPipe: stderrPipe
          )
        )
      } catch {
        return .failure(
          LeatherProcessAdapterError.processStartFailed(error.localizedDescription)
            .localizedDescription)
      }
    }
  }

  private static func runOneShot(arguments: [String]) -> LeatherCoreResult<String> {
    switch processURLResult {
    case .failure(let message):
      return .failure(message)
    case .success(let processURL):
      let process = Process()
      let outputPipe = Pipe()
      let stderrPipe = Pipe()
      process.executableURL = processURL
      process.arguments = arguments
      process.standardOutput = outputPipe
      process.standardError = stderrPipe
      do {
        try process.run()
        process.waitUntilExit()
        let output = outputPipe.fileHandleForReading.readDataToEndOfFile()
        let stderr = stderrPipe.fileHandleForReading.readDataToEndOfFile()
        if process.terminationStatus != 0 {
          let message = String(data: stderr, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
          return .failure(
            message?.isEmpty == false ? message! : AppStrings.tr("core.error.process_failed"))
        }
        let result = (String(data: output, encoding: .utf8) ?? "")
          .trimmingCharacters(in: .whitespacesAndNewlines)
        return .success(result)
      } catch {
        return .failure(
          LeatherProcessAdapterError.processStartFailed(error.localizedDescription)
            .localizedDescription)
      }
    }
  }

  static func decodeCoreFailure(json: String) -> CoreFailure? {
    guard let data = json.data(using: .utf8) else { return nil }
    return try? JSONDecoder().decode(CoreErrorEnvelope.self, from: data).error
  }

  static func decodeErrorMessage(json: String) -> String? {
    decodeCoreFailure(json: json)?.localizedDescription
  }

  static func localizedCoreErrorMessage(_ error: CoreFailure) -> String {
    if error.code == "unresolvedDimension" {
      return AppStrings.tr("core.error.unresolved_dimension")
    }
    let details = error.details?.objectValue ?? [:]
    switch error.code {
    case "constraintInsufficientTargets":
      let constraintKind = localizedConstraintKind(details["constraintKind"]?.stringValue)
      let actual = details["actualTargetCount"]?.intValue
      let required = details["requiredTargetCount"]?.intValue
      let expectedKinds = localizedExpectedTargetKinds(
        details["expectedTargetKinds"]?.stringArrayValue)
      if let actual, let required, !expectedKinds.isEmpty {
        return AppStrings.tr(
          "core.error.constraint_insufficient_targets", constraintKind, required, actual,
          expectedKinds)
      }
      return AppStrings.tr("core.error.constraint_targets_missing", constraintKind)
    case "invalidConstraintTarget":
      let constraintKind = localizedConstraintKind(details["constraintKind"]?.stringValue)
      let expectedKinds = localizedExpectedTargetKinds(
        details["expectedTargetKinds"]?.stringArrayValue)
      if expectedKinds.isEmpty {
        return AppStrings.tr("core.error.invalid_constraint_target", constraintKind)
      }
      return AppStrings.tr("core.error.constraint_expected_targets", constraintKind, expectedKinds)
    case "duplicateConstraint":
      switch details["constraintKind"]?.stringValue {
      case "distance", "segmentLength":
        return AppStrings.tr("core.error.duplicate_length_dimension")
      case "horizontalDistance", "verticalDistance", "pointLineDistance", "lineLineDistance",
        "angle", "radius", "diameter", "ellipseFirstAxis", "ellipseSecondAxis", "ellipseAngle":
        return AppStrings.tr("core.error.duplicate_driving_dimension")
      default:
        break
      }
      let constraintKind = localizedConstraintKind(details["constraintKind"]?.stringValue)
      return AppStrings.tr("core.error.duplicate_constraint", constraintKind)
    case "conflictingConstraint":
      let constraintKind = localizedConstraintKind(details["constraintKind"]?.stringValue)
      return AppStrings.tr(
        "core.error.conflicting_constraint", constraintKind, constraintFailureAction(details))
    case "brokenReference":
      return AppStrings.tr("core.error.broken_reference")
    case "invalidValue":
      return AppStrings.tr("core.error.invalid_value")
    case "renderEmptyPages":
      return AppStrings.tr("core.error.render_empty_pages")
    case "renderInvalidPageSize":
      return AppStrings.tr("core.error.render_invalid_page_size")
    case "renderPageCountMismatch":
      return AppStrings.tr("core.error.render_page_count_mismatch")
    case "renderUnsupportedRotation":
      return AppStrings.tr("core.error.render_unsupported_rotation")
    case "outputOutOfGridBounds":
      return AppStrings.tr("core.error.output_out_of_grid_bounds")
    default:
      return error.message.isEmpty
        ? AppStrings.tr("core.error.process_returned_error")
        : error.message
    }
  }

  private static func localizedExpectedTargetKinds(_ values: [String]?) -> String {
    guard let values, !values.isEmpty else {
      return ""
    }
    return values.map(localizedTargetKind).joined(
      separator: AppStrings.tr("core.target_kind.separator"))
  }

  private static func localizedConstraintKind(_ value: String?) -> String {
    guard let value else {
      return AppStrings.tr("core.constraint_fallback")
    }
    return constraintDisplayName(from: value)
  }

  private static func constraintFailureAction(_ details: [String: CoreJSONValue]) -> String {
    switch details["commandKind"]?.stringValue {
    case "updateConstraint":
      return AppStrings.tr("core.constraint_action_update_failed")
    default:
      return AppStrings.tr("core.constraint_action_add_failed")
    }
  }

  private static func localizedTargetKind(_ value: String) -> String {
    switch value {
    case "point": return AppStrings.tr("core.target_kind.point")
    case "line": return AppStrings.tr("core.target_kind.line")
    case "circle": return AppStrings.tr("core.target_kind.circle")
    case "arc": return AppStrings.tr("core.target_kind.arc")
    case "ellipse": return AppStrings.tr("tool.ellipse")
    case "centerLine": return AppStrings.tr("core.target_kind.center_line")
    case "entity": return AppStrings.tr("core.target_kind.entity")
    case "controlPoint": return AppStrings.tr("core.target_kind.control_point")
    default: return value
    }
  }

  private static func majorVersion(from version: String) -> UInt32 {
    let major = version.split(separator: ".").first.map(String.init) ?? "0"
    return UInt32(major) ?? 0
  }
}
