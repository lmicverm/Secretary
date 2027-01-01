# Secretary

Local-first digital secretary for personal + BV documents on **macOS** and **iOS**.

Documents live as a real folder tree (Finder / Files). Classification *is* the path. A rebuildable SQLite + FTS5 index powers search, OCR text, favorites, and expiry reminders. Sync uses **iCloud Drive** when the paid-team entitlements are enabled — no always-on Mac server.

## Requirements

- Xcode 15+ (macOS 14+, iOS 17+)
- A free **Personal Team** is enough to run **SecretaryMac** Debug locally
- A paid Apple Developer team is required for iCloud Drive (`iCloud.be.vermeir.secretary`) and for installing on a physical iPhone

## Install on the Mac

Double-click [`install-mac.command`](install-mac.command) in Finder. It builds Secretary, puts it in Applications and opens it. Xcode has to be installed but does not need to be open. After an update (`git pull`), double-click it again; your documents and settings stay.

It signs with the team you selected in Xcode, or for this Mac only when there is none. Without a team, macOS asks for access to the saved mailbox key after each update: enter your Mac password and choose **Always Allow**. Like Debug, this build uses the local library, not iCloud.

## Open & run from Xcode (Mac, Personal Team)

Use the **SecretaryMac** scheme. Do **not** run the iOS **Secretary** scheme as “Designed for iPad” on the Mac — that path is a different target and still expects device/iCloud signing.

1. Open [`Secretary.xcodeproj`](Secretary.xcodeproj) in Xcode.
2. In the scheme menu, choose **SecretaryMac** (not **Secretary**).
3. Select the **SecretaryMac** target → **Signing & Capabilities**.
4. Set **Team** to your **Personal Team** (free Apple ID).
5. Leave the configuration as **Debug** (the default for Run). Debug uses [`Secretary-macOS-Debug.entitlements`](Apps/Secretary/Resources/Secretary-macOS-Debug.entitlements): sandbox + file/network access, **no iCloud**. Xcode can then create a Mac development profile.
6. Run (⌘R). The library lives under Application Support (`~/Library/Application Support/Secretary`) unless you pick a custom folder in Settings.

Personal Team = **local library only**. iCloud Drive is not available on a free team.

## iCloud (paid Apple Developer team)

Release builds of SecretaryMac keep iCloud via [`Secretary-macOS.entitlements`](Apps/Secretary/Resources/Secretary-macOS.entitlements).

1. Join the [Apple Developer Program](https://developer.apple.com/programs/).
2. Set **Team** on `Secretary`, `SecretaryMac`, and `ShareExtension` to that paid team.
3. In [Certificates, Identifiers & Profiles](https://developer.apple.com/account/), create the iCloud container `iCloud.be.vermeir.secretary` (or change the ID in the Release/iOS entitlements + `LibraryLocation.swift` to match yours).
4. For a Mac Release build, confirm **SecretaryMac** → **Release** still uses `Secretary-macOS.entitlements` (iCloud Cloud Documents + ubiquity container).
5. Run **SecretaryMac** (Release) on Mac, or **Secretary** on an iPhone.

The app already falls back to Application Support when the iCloud container is missing or unsigned — Debug Personal Team uses that path.

Core library smoke checks (no Xcode.app required if Command Line Tools can build):

```bash
cd Packages/SecretaryCore
swift build
swift run SecretarySmoke
```

Regenerate the Xcode project after adding source files:

```bash
python3 Scripts/generate_xcodeproj.py
```

Tests (needs Xcode): `swift test` in `Packages/SecretaryCore`.

## Automatic filing

While Secretary is running it checks the mailbox and the Drop folder every five minutes, and again when it comes to the front. Every new document is read (OCR if needed) and then either filed or left in the Inbox:

- **Clear:** filed in the right folder, listed under **Filed automatically** until you choose **Looks right** or **Back to Inbox**. A document you send back is never filed automatically again.
- **Unclear:** stays in the Inbox with suggestions. That includes documents that fit two folders, possible duplicates and unreadable scans.

Confirming or moving a document teaches Secretary where similar ones belong. Unconfirmed automatic moves teach nothing.

Set this up under **Settings → Automation**:

1. Enter your **company name** and **VAT number**. Documents that name the company go to `BV`, the rest to `Personal`. Without this, invoices usually wait in the Inbox.
2. On the Mac, turn on **Open Secretary at login** so mail is picked up without thinking about it.

The rules know Belgian paperwork in Dutch, including compound words ("woningverzekering", "waterfactuur"), and the common French and English terms. They live in [`TopicClassifier.swift`](Packages/SecretaryCore/Sources/SecretaryCore/Classification/TopicClassifier.swift). When you add one, add a sample to [`DutchSamples.swift`](Packages/SecretaryCore/Tests/SecretaryCoreTests/DutchSamples.swift).

## Mail

Secretary reads a dedicated [AgentMail](https://agentmail.to) address (**Settings → Mailbox**). Forward documents to it, or give it to suppliers.

- Attachments are imported one by one. The sender, subject and text of the email go into the notes, so they are searchable and help with filing.
- An email without a usable attachment is kept as a `.txt` document. Switch this off under **Settings → Automation**.
- If a download fails, the email is tried again at the next check.

## Library layout

```
Secretary/
  Inbox/
  Personal/{Insurance,Tax,Banking,School,Housing,Identity,Health,Vehicles,Work}/
  BV/{Governance,Tax,Accounting,Banking,Insurance,SocialSecretariat,Contracts,Invoices}/
  .secretary/index.sqlite, automation.json, …
```

Filenames: `YYYY-MM-DD__type__short-title.ext`

## Features

| Feature | Mac | iOS |
|---|---|---|
| Import / drag-drop | yes | Photos, Files |
| Document scanner | — | VisionKit |
| AgentMail (attachments and email text) | yes | yes |
| Automatic filing, with undo | yes | yes, while open |
| Word / OpenDocument text | yes | — |
| Classify (move into tree) | yes | yes |
| Find in open PDF (⌘F) | yes | preview find bar |
| Resizable detail split | yes (persisted) | stacked |
| Category list grouped by year / type | yes | yes |
| Invoice paid / unpaid | yes | yes |
| Search (name, notes, OCR, FTS) | yes | yes |
| Reveal in Finder / Open | yes | Share |
| Favorites + iCloud download | yes | yes |
| Duplicate detection (SHA-256) | yes | yes |
| Expiry reminders | yes | yes |
| Share extension → Inbox | — | yes |
| Rebuild index | yes | yes |

## Architecture

- [`Packages/SecretaryCore`](Packages/SecretaryCore) — folder schema, import/classify, SQLite FTS5, OCR (PDFKit + Vision), Spotlight, reminders
- [`Apps/Secretary`](Apps/Secretary) — shared SwiftUI UI + platform targets
- [`Apps/ShareExtension`](Apps/ShareExtension) — “Save to Secretary”

Files on disk are the source of truth. Use **Rebuild Index** if the database ever drifts.

## Document understanding

On-device only. **No cloud LLM** unless you later opt in.

| Path | Enabled when | What runs |
|---|---|---|
| **Foundation Models** (Apple Intelligence, preferred) | **macOS 26+ / iOS 26+** *and* the app is built with an SDK that includes the `FoundationModels` framework (Xcode that ships Apple Intelligence). Apple Intelligence must be available on the device. | `LanguageModelSession` on-device after OCR (`extractAsync`). Junk titles are still filtered. If the model is missing or throws, we fall back. |
| **Heuristic** (always compiled) | **macOS 14 / iOS 17+** — current deployment, including Personal Team Debug and any machine without Apple Intelligence | Filename + OCR + NaturalLanguage + Belgian invoice/tax patterns. This is what **Move** uses so classify never blocks on a model. |

Weak linking: `FoundationModelUnderstanding.swift` is wrapped in `#if canImport(FoundationModels)`. Every `FoundationModels` symbol is also behind `#available(macOS 26.0, iOS 26.0, *)`. Xcode 15 never compiles those blocks (`canImport` is false). Deploy target stays macOS 14 / iOS 17.

Classify always writes `YYYY-MM-DD__type__{slug(cleaned title)}.ext` from the cleaned title — never raw OCR tokens (`PfO6D4aa`, `import`, …).
