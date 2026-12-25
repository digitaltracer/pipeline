import Foundation

/// The line protocol between Pipeline and its MCP helper: one JSON object per line each way.
/// A request is `{"id": 1, "method": "applications.find", "params": {...}}`; the reply carries the
/// same id and either `result` or `error` (`{"code": "...", "message": "..."}`).
public enum PipelineBridgeMethod: String, CaseIterable, Sendable {
    case status
    case overview
    case findApplications = "applications.find"
    case getApplication = "applications.get"
    case findContacts = "contacts.find"
    case previewImport = "import.preview"
    case submitImport = "import.submit"
}

/// Error codes the app sends back; the helper passes the message of the known ones on unchanged.
public enum PipelineBridgeErrorCode: String, Sendable {
    case invalidRequest = "invalid_request"
    case unknownMethod = "unknown_method"
    case invalidParams = "invalid_params"
    case invalidImport = "invalid_import"
    case notFound = "not_found"
    case locked
    case failed

    /// Messages written for the model to act on, so the code adds nothing.
    var speaksForItself: Bool {
        switch self {
        case .locked, .invalidImport, .notFound, .invalidParams: return true
        case .invalidRequest, .unknownMethod, .failed: return false
        }
    }
}
