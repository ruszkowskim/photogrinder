# PhotoGrinder

A fast, native iOS 17+ SwiftUI + PhotoKit app for cleaning up your iCloud Photos month by month using a dating-app style swipe deck.

## Features

- **Browse by Month & Year**: Automatically groups your photo library into monthly buckets (`December 2022`, `November 2022`, etc.) with year quick-jump pills, progress bars, and `All / To Clean / Completed` filters.
- **Quick-Clean Smart Buckets & Large Videos Cleaner**: Dedicated horizontal shortcuts for **Videos** (sorted largest-first with muted auto-looping previews, duration, and file-size badges), **Screenshots**, **Large Photos**, and non-empty **Albums** (such as WhatsApp).
- **Tinder-Style Swipe Deck**:
  - **Swipe Left** (or tap **Trash**) to stage a photo or video for deletion.
  - **Swipe Right** (or tap **Keep**) to keep an item.
  - **Pinch, Pan & Double-Tap Zoom** (`1×` to `5×`) + **Favorite ❤️** bookmarking right on the swipe card.
  - **Horizontal Filmstrip Preview**: Browse previous & upcoming items with Keep/Trash indicators and tap to jump/revisit.
  - **Undo** button to step back immediately if you swipe too fast.
  - Tap any photo to inspect date, resolution, and badges (`Screenshot`, `Live`, `HDR`, `Portrait`, `Favorite`).
- **On-Device Similar & Duplicate Photo Grouping (`SimilarPhotosView`)**: Uses Apple Vision (`VNGenerateImageFeaturePrintRequestRevision2`) + Laplacian sharpness scoring to cluster near-identical bursts and duplicates (either across your recent 250 photos from the home screen, or scoped inside any month). Automatically picks the sharpest/favorite **BEST** shot, supports full-screen zoom inspection before staging, lets you adjust sensitivity (`Duplicates`, `Similar`, `Same Scene`) instantaneously, and stages the rest for Trash in one tap.
- **Safe Two-Step Deletion**: Staged items are reviewed in a **Review & Delete** grid showing estimated storage freed, with full-screen zoom/video preview and tap-to-rescue. Confirmed deletions use a single batched PhotoKit change request (`PHAssetChangeRequest.deleteAssets`) and move items into Apple Photos → **Recently Deleted** (recoverable for 30 days).
- **Persistent Progress**: Your Keep/Trash decisions are saved atomically on-device so you can clean a month across multiple sessions.

## Performance Architecture

1. **$O(K \log N)$ Month Indexing (`MonthBucketIndexer`)**: Queries `PHAsset` sorted by `creationDate DESC` and uses adaptive binary search at each month boundary instead of scanning all $N$ photos linearly. For a 100,000-photo library across 100 months, indexing inspects ~1,700 metadata entries instead of 100,000.
2. **Sliding-Window iCloud Preheating (`PhotoImageLoader` + `PreheatWindowCalculator`)**: Keeps the next 8 upcoming cards and previous 2 cards (for instant Undo) preheated via `PHCachingImageManager` with opportunistic two-stage delivery and iCloud download progress reporting.
3. **Lazy File-Size Estimation**: Only queries `PHAssetResource` byte sizes for the subset of photos staged in Trash, keeping scrolling and swiping instant.

## Opening in Xcode & Running on iPhone

1. Open `PhotoGrinder.xcodeproj` in Xcode 15 or Xcode 16+.
2. Select the `PhotoGrinder` target → **Signing & Capabilities** → choose your Apple ID **Team** (and optionally update the Bundle Identifier if needed).
3. Connect your iPhone (or choose an iOS 17+ Simulator) and press **Cmd + R**.

## Running Unit Tests

The pure domain and indexing engine (`PhotoGrinderCore`) is also exposed as a Swift Package so tests can run directly via SwiftPM:

```bash
swift test
```
