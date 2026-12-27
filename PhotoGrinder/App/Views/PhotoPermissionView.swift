import Photos
import SwiftUI
import UIKit

struct PhotoPermissionView: View {
    let photoService: PhotoLibraryService

    private var isDeniedOrRestricted: Bool {
        photoService.authorizationStatus == .denied || photoService.authorizationStatus == .restricted
    }

    var body: some View {
        VStack(spacing: 28) {
            Spacer()

            ZStack {
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Color.indigo.opacity(0.35), Color.blue.opacity(0.18)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 112, height: 112)

                Image(systemName: "photo.stack.fill")
                    .font(.system(size: 48, weight: .semibold))
                    .foregroundStyle(.white)
            }

            VStack(spacing: 12) {
                Text("PhotoGrinder")
                    .font(.largeTitle.bold())

                Text("Clean your iCloud Photos month by month at swipe speed.")
                    .font(.headline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
            }

            VStack(alignment: .leading, spacing: 16) {
                featureRow(
                    icon: "arrow.left.circle.fill",
                    color: .red,
                    title: "Swipe Left to Trash",
                    subtitle: "Quickly mark blurry shots, duplicates, and clutter."
                )
                featureRow(
                    icon: "arrow.right.circle.fill",
                    color: .green,
                    title: "Swipe Right to Keep",
                    subtitle: "Your favorites stay untouched with instant Undo."
                )
                featureRow(
                    icon: "checkmark.shield.fill",
                    color: .blue,
                    title: "Safe Two-Step Delete",
                    subtitle: "Nothing is deleted until you confirm. Photos move to Apple's Recently Deleted for 30 days."
                )
            }
            .padding(20)
            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .padding(.horizontal, 20)

            Spacer()

            VStack(spacing: 12) {
                if isDeniedOrRestricted {
                    Text("Photo Library access is currently disabled in Settings.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)

                    Button {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    } label: {
                        Text("Open iOS Settings")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 16)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.indigo)
                } else {
                    Button {
                        Task {
                            await photoService.requestAuthorization()
                        }
                    } label: {
                        Text("Grant Photo Library Access")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 16)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.indigo)
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 28)
        }
        .background(Color(.systemBackground))
    }

    private func featureRow(icon: String, color: Color, title: String, subtitle: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: icon)
                .font(.title2)
                .foregroundStyle(color)
                .frame(width: 28)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}
