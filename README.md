<div align="center">

# ios-passport

**Read a passport on an iPhone: scan the photo page, read the chip, and give your server the evidence to verify it.**

![Swift 5.9+](https://img.shields.io/badge/Swift-5.9%2B-F05138?logo=swift&logoColor=white)
![iOS 17+](https://img.shields.io/badge/iOS-17%2B-000000?logo=apple&logoColor=white)
![SwiftPM](https://img.shields.io/badge/SwiftPM-compatible-brightgreen)
![Built on NFCPassportReader 3.0.1](https://img.shields.io/badge/built%20on-NFCPassportReader%203.0.1-blue)
![Version 0.1.0](https://img.shields.io/badge/version-0.1.0-orange)

[Why](#why) ·
[Features](#features) ·
[How it works](#how-it-works) ·
[Installation](#installation) ·
[Quick start](#quick-start) ·
[Your server](#what-your-server-must-check) ·
[Status](#how-it-was-checked)

</div>

---

## Why

[NFCPassportReader](https://github.com/AndyQ/NFCPassportReader) (MIT) is the open-source library for reading a
passport chip on iOS. It does the chip protocol and its cryptography well. Paid SDKs add the parts around it: a
camera scan of the code, a read that survives a lost chip, clear errors, and a result a server can verify.

`ios-passport` adds those parts. It wraps NFCPassportReader 3.0.1 and does not fork it, so its fixes keep
arriving. The module is `IOSPassport`.

> [!NOTE]
> Version 0.1.0 has not yet been run on a real passport or a real phone. See [How it was checked](#how-it-was-checked).

## Table of contents

- [Why](#why)
- [Features](#features)
- [How it works](#how-it-works)
- [Installation](#installation)
- [Quick start](#quick-start)
- [API overview](#api-overview)
- [What goes to your server](#what-goes-to-your-server)
- [What your server must check](#what-your-server-must-check)
- [Compared with NFCPassportReader alone](#compared-with-nfcpassportreader-alone)
- [Left out on purpose](#left-out-on-purpose)
- [Known limits](#known-limits)
- [How it was checked](#how-it-was-checked)
- [Roadmap](#roadmap)
- [Acknowledgements](#acknowledgements)

## Features

- 🔢 **Check digits decide.** Letters read for digits are repaired only where digits alone can be, and a wrong
  repair fails its check digit. Read `Sources/IOSPassport/Mrz.swift`.
- 🎞️ **Frames must agree before a scan is believed.** The name has no check digit, so the name most frames gave
  wins. Read `MrzConsensus.swift`.
- 🔁 **One NFC sheet that retries when the chip is lost.** It never retries a refused code, and it starts no new
  attempt late in the 60 seconds iOS allows. Read `ChipSession` in `PassportChipReader.swift` and
  `ChipRetryPolicy` in `ChipFailure.swift`.
- 🧭 **Guidance that moves with each attempt:** front cover, then back cover, then the photo page. Read
  `ChipGuidance` in `ChipFailure.swift`.
- 🚦 **Failures the app can act on:** wrong code, lost chip, timed out, not a passport, cancelled. The person
  never sees the reader's own words. Read `ChipFailure.swift`.
- 📦 **Evidence that refuses a bad read.** A missing file or a file under the wrong label stops it. Only the bytes
  as read go up, never anything parsed from them and never the face image. Read `ChipEvidence.swift`.
- ✍️ **The chip signs your server's challenge.** A copied chip has no private key, so it fails on the server, not
  on the phone. Read `readOnce` in `PassportChipReader.swift`.
- 💻 **Builds and tests on a Mac with no NFC.** NFCPassportReader is linked on iPhone and iPad only. Read
  `Package.swift`.

## How it works

```mermaid
flowchart TD
    A["1. Camera scans the code on the photo page<br/>MrzScannerView, MrzRules, MrzConsensus"] --> B["2. Your server makes a one-time challenge<br/>8 random bytes"]
    B --> C["3. NFC chip read, with retry<br/>PassportChipReader"]
    C --> D["4. Evidence as JSON<br/>ChipEvidence"]
    D --> E["5. Your server verifies<br/>signature, hashes, challenge"]
```

The code on the photo page is the key that unlocks the chip. The phone never decides whether the passport is
genuine: your server does.

## Installation

### Swift Package Manager

In `Package.swift`:

```swift
dependencies: [
    .package(url: "https://github.com/aaryanporwal/ios-passport", branch: "main"),
],
targets: [
    .target(name: "YourApp", dependencies: [
        .product(name: "IOSPassport", package: "ios-passport"),
    ]),
]
```

Or in Xcode: **File > Add Package Dependencies**, then paste the repository URL.

> [!NOTE]
> The repository is private, so Xcode needs a GitHub account that can read it.

### Requirements

- iOS 17 or later. The package also builds on macOS 13 for tests, without the chip reader and the camera view.
- The "NFC Tag Reading" entitlement on the App ID.
- These keys in `Info.plist`:

```xml
<key>NFCReaderUsageDescription</key>
<string>Read the chip in your passport.</string>
<key>NSCameraUsageDescription</key>
<string>Scan the code on your passport's photo page.</string>
<key>com.apple.developer.nfc.readersession.iso7816.select-identifiers</key>
<array>
    <string>A0000002471001</string>
</array>
```

## Quick start

```swift
import IOSPassport

// 1. The code on the photo page, live through the camera. Nothing is stored or sent.
MrzScannerView { mrz in scanned = mrz }

// 2. A one-time challenge from your server (8 bytes), then the chip.
switch await PassportChipReader.read(accessKey: mrz.chipAccessKey, challenge: challenge) {
case .success(let read):
    // 3. Send it. Your server's answer is the result, not anything the phone thinks.
    let body = try read.evidence.jsonData()
case .failure(let failure):
    show(failure.message) // .wrongKey: scan again. .cancelled: nothing to say.
}
```

<details>
<summary><b>Read from a chip simulator</b></summary>

<br/>

`PassportChipReader.read(tag:accessKey:challenge:)` reads from an `NFCISO7816Tag` you supply, with no NFC sheet
and no retry. Use it to test against a simulated chip in the iOS Simulator.

</details>

<details>
<summary><b>Change when it retries</b></summary>

<br/>

```swift
let policy = ChipRetryPolicy(maxAttempts: 2, retryWindow: 30)
let result = await PassportChipReader.read(accessKey: key, challenge: challenge, policy: policy)
```

The default is 3 attempts, and no new attempt after 40 seconds.

</details>

## API overview

| Type | File in `Sources/IOSPassport` | What it does |
| --- | --- | --- |
| `MrzScannerView` | `MrzScannerView.swift` | Live camera view (SwiftUI) that reads the code on the photo page |
| `PassportMrz` | `Mrz.swift` | The code as read: number, names, dates, and `chipAccessKey` |
| `MrzRules` | `Mrz.swift` | The two lines, their check digits and misread repair |
| `MrzConsensus` | `MrzConsensus.swift` | Agreement between camera frames |
| `PassportChipReader` | `PassportChipReader.swift` | Shows the NFC sheet and reads the chip, with retry |
| `ChipRead` | `PassportChipReader.swift` | A finished read: evidence, the chip's own code, attempts |
| `ChipRetryPolicy` | `ChipFailure.swift` | When to try again without asking |
| `ChipGuidance` | `ChipFailure.swift` | The words on the NFC sheet for each attempt |
| `ChipFailure` | `ChipFailure.swift` | Why a read ended, and what to tell the person |
| `ChipEvidence` | `ChipEvidence.swift` | What goes to your server, `Encodable`, with `jsonData()` |
| `AccessProtocol` | `AccessProtocol.swift` | How the chip was unlocked: PACE or BAC |

## What goes to your server

COM, DG1, DG14, DG15 and SOD exactly as read, the chip's signature over the challenge when it has a DG15 key, how
the chip was unlocked, and the phone's view of chip authentication. Never the face image (DG2), which is not read.

```json
{
  "accessProtocol": "PACE-GM",
  "activeAuthentication": { "signature": "<base64>" },
  "challenge": "<base64, 8 bytes>",
  "chipAuthentication": "passed",
  "files": { "com": "<base64>", "dg1": "<base64>", "dg14": null, "dg15": "<base64>", "sod": "<base64>" },
  "reader": { "library": "ios-passport", "version": "0.1.0" }
}
```

| Field | Values |
| --- | --- |
| `accessProtocol` | `PACE-GM`, `PACE-IM`, `PACE-CAM`, `BAC` |
| `chipAuthentication` | `passed`, `failed`, `unsupported`. A hint only. |
| `files.*` | Base64 of the file as read, tag included. `null` when the chip does not have it. |
| `activeAuthentication` | `null` when the chip has no DG15 key. |

## What your server must check

> [!IMPORTANT]
> This package proves nothing by itself. The phone's opinion is never the proof.

1. Make the challenge: 8 random bytes, used once, and remembered until the evidence comes back.
2. Run passive authentication: check the SOD's signature up to the issuing country's certificate, from a CSCA
   master list (ICAO 9303-11, 5.1).
3. Check that the hash of each file matches the hash the SOD lists for it.
4. When there is a signature, verify it over its own challenge with the key in DG15 (active authentication, ICAO
   9303-11, 6.1).
5. Read the name, number and dates from DG1 itself, never from the phone.

## Compared with NFCPassportReader alone

| Gap in NFCPassportReader | Here |
| --- | --- |
| No camera scan of the code | `MrzScannerView`, `MrzRules`, `MrzConsensus` |
| One attempt, a lost chip ends the read | `PassportChipReader`: one NFC sheet that retries (`ChipRetryPolicy`) |
| Generic errors and messages | `ChipFailure`, `ChipGuidance` |
| No defined output for a server | `ChipEvidence`, as JSON |
| Clone check judged on the phone | The chip signs your server's challenge, your server checks it |
| No country certificate list | Not here: verifying is your server's job ([what it must check](#what-your-server-must-check)) |

## Left out on purpose

- Fingerprints and iris (terminal authentication): only governments are given the certificates.
- PACE with chip authentication mapping (PACE-CAM) as its own protocol: such chips are read with generic mapping.
- Face match and liveness: do it with a dedicated provider.
- ID cards and driver licences.

## Known limits

- A chip with chip authentication but no active authentication key cannot be proven genuine to your server: the
  phone's `chipAuthentication` is a hint. Paid SDKs drive the chip from their server to close this.
- There is no tested country list.

## How it was checked

As of 4 Dec 2026:

| Check | Result |
| --- | --- |
| Unit tests on macOS (`swift test`) | ✅ 21 pass |
| Package build for the iOS Simulator | ✅ Succeeds |
| Chip simulator self-test in an app built with this code: a good chip and a tampered chip (BAC, with COM, DG1 and SOD only) | ✅ Both pass |
| The NFC sheet and its retry, on a real phone and passport | ⏳ Not yet run |
| PACE, chip authentication and active authentication | ⏳ Not yet run |
| The camera scanner (`MrzScannerView`) | ⏳ Compiles, not yet run |

To run the unit tests, on a Mac:

```bash
swift test
```

## Roadmap

Planned, not done:

- [ ] Tests on real passports, starting with Australian and Indian e-passports.
- [ ] Hints for where the NFC antenna sits on each iPhone model.
- [ ] Android, later. This package is iOS only.

## Acknowledgements

- [NFCPassportReader](https://github.com/AndyQ/NFCPassportReader) by AndyQ (MIT): the chip protocol and its
  cryptography.
- ICAO Doc 9303: the passport code, the chip's files and its security.
