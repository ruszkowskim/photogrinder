import Foundation

/// Formats byte counts into human-readable file sizes (e.g., "84.2 MB").
public enum ByteSizeFormatter {
    public static func format(_ bytes: Int64) -> String {
        guard bytes > 0 else { return "0 MB" }
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.allowedUnits = [.useBytes, .useKB, .useMB, .useGB]
        return formatter.string(fromByteCount: bytes)
    }
}
