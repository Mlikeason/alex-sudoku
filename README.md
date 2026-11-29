# Sudoku Swift (Alex Sudoku)

An offline-first Sudoku project containing a native iOS SwiftUI app (**Sudoku Swift**), a standalone single-file Web app, and a static support & privacy site.

## Repository Structure

```text
.
├── index.html            # Standalone Web Sudoku app (MRV bitmask generator, Undo, Notes, Pause, localStorage save)
├── icon-32.png           # Web favicon
├── icon-180.png          # Web Apple Touch Icon
├── ios/                  # Native iOS SwiftUI app (iOS 17+, Apple Pencil MNIST recognition, Daily Challenge, iPhone Duo Head-to-Head)
│   ├── project.yml       # XcodeGen specification
│   ├── AlexSudoku/       # App source code & CoreML MNISTClassifier.mlmodel
│   ├── UnitTests/        # XCTest unit test target (AlexSudokuTests)
│   ├── UITests/          # XCUITest target (AlexSudokuUITests)
│   └── Tests/            # Lightweight standalone swiftc verification scripts
├── website/sudokuA/      # Support & Privacy Policy static pages (https://zhuhong.me/sudokuA/)
└── AppStore/             # App Store submission notes, artwork, and screenshots
```

## iOS Development

### Regenerate Xcode Project (XcodeGen)

```bash
xcodegen generate --spec ios/project.yml --project ios
```

### Run Unit Tests (XCTest)

```bash
xcodebuild test \
  -project ios/AlexSudoku.xcodeproj \
  -scheme AlexSudoku \
  -destination 'platform=iOS Simulator,name=iPhone Duo' \
  -only-testing:AlexSudokuTests
```

### Run Standalone Core Verification Script

```bash
swiftc -O -parse-as-library \
  ios/AlexSudoku/Puzzle.swift \
  ios/AlexSudoku/DailyChallenge.swift \
  ios/AlexSudoku/Game.swift \
  ios/Tests/verify.swift \
  ios/Tests/verifyDaily.swift \
  -o /tmp/sudoku_verify && /tmp/sudoku_verify && rm -f /tmp/sudoku_verify
```

## Web App

Open `index.html` directly in any browser or serve the repository root over HTTP.
