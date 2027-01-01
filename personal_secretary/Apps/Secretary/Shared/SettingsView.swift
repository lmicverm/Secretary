import SecretaryCore
import SwiftUI
#if os(macOS)
import AppKit
import ServiceManagement
#else
import UIKit
#endif

enum SettingsTab: String, Hashable {
    case library
    case intake
    case mailbox
}

struct SettingsView: View {
    @EnvironmentObject private var store: LibraryStore
    var initialTab: SettingsTab = .library
    @State private var selectedTab: SettingsTab
    @State private var automation = AutomationSettings()
    #if os(macOS)
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var launchAtLoginError: String?
    #endif
    @State private var newCategorySpace: DocumentSpace = .personal
    @State private var newCategoryName = ""
    @State private var apiKey = MailboxSettings.apiKey ?? ""
    @State private var showAPIKey = false
    @State private var mailboxUsername = "secretary"
    @State private var availableInboxes: [AgentMailClient.InboxInfo] = []
    @State private var selectedInboxId: String = MailboxSettings.inboxId ?? ""
    @State private var isLoadingInboxes = false
    @State private var mailboxError: String?
    @State private var mailboxSuccess: String?
    @State private var isFetchingMail = false
    @State private var keyIsStored = MailboxSettings.apiKey != nil

    init(initialTab: SettingsTab = .library) {
        self.initialTab = initialTab
        _selectedTab = State(initialValue: initialTab)
    }

    var body: some View {
        TabView(selection: $selectedTab) {
            libraryTab
                .tabItem { Label("Library", systemImage: "folder") }
                .tag(SettingsTab.library)
            intakeTab
                .tabItem { Label("Automation", systemImage: "wand.and.stars") }
                .tag(SettingsTab.intake)
            mailboxTab
                .tabItem { Label("Mailbox / AgentMail", systemImage: "envelope") }
                .tag(SettingsTab.mailbox)
        }
        #if os(macOS)
        .frame(minWidth: 540, minHeight: 640)
        #endif
        .tint(SecretaryTheme.accent)
        .onAppear { applyPendingTab() }
        .onChange(of: store.pendingSettingsTab) { _, _ in
            applyPendingTab()
        }
    }

    private func applyPendingTab() {
        if store.pendingSettingsTab == "mailbox" {
            selectedTab = .mailbox
            store.pendingSettingsTab = nil
        }
    }

    private var libraryTab: some View {
        Form {
            Section {
                LabeledContent("Path") {
                    Text(store.rootPath)
                        .font(SecretaryTheme.Typography.metadata)
                        .foregroundStyle(SecretaryTheme.textTertiary)
                        .lineLimit(2)
                        .textSelection(.enabled)
                        .frame(maxWidth: 280, alignment: .trailing)
                }
                LabeledContent("Source") {
                    Text(store.usingCustomRoot ? "Custom folder" : (store.usingiCloud ? "iCloud Drive" : "Local"))
                        .font(SecretaryTheme.Typography.caption)
                        .foregroundStyle(SecretaryTheme.textSecondary)
                }
                #if os(macOS)
                Button {
                    store.chooseLibraryRoot()
                } label: {
                    Text("Choose library folder…")
                        .font(SecretaryTheme.Typography.caption)
                }
                .buttonStyle(.bordered)
                
                if store.usingCustomRoot {
                    Button {
                        store.resetLibraryRootToDefault()
                    } label: {
                        Text("Reset to default")
                            .font(SecretaryTheme.Typography.caption)
                    }
                    .buttonStyle(.bordered)
                }
                #endif
            } header: {
                Text("Location")
            }

            Section {
                Button {
                    Task { await store.indexPendingDocuments() }
                } label: {
                    Label("Index pending documents", systemImage: "arrow.triangle.2.circlepath")
                        .font(SecretaryTheme.Typography.caption)
                }
                .buttonStyle(.bordered)
                
                Button {
                    store.rebuildIndex()
                } label: {
                    Label("Rebuild full index", systemImage: "arrow.clockwise")
                        .font(SecretaryTheme.Typography.caption)
                }
                .buttonStyle(.bordered)
            } header: {
                Text("Index")
            } footer: {
                Text("Rebuilding re-runs OCR and recreates the search index.")
                    .font(SecretaryTheme.Typography.metadata)
                    .foregroundStyle(SecretaryTheme.textTertiary)
            }

            Section {
                Picker("Space", selection: $newCategorySpace) {
                    ForEach(DocumentSpace.allCases) { Text($0.displayName).tag($0) }
                }
                .font(SecretaryTheme.Typography.caption)
                
                TextField("New category name", text: $newCategoryName)
                    .font(SecretaryTheme.Typography.bodySecondary)
                
                Button {
                    let name = newCategoryName.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !name.isEmpty else { return }
                    store.addCategory(space: newCategorySpace, name: name)
                    newCategoryName = ""
                } label: {
                    Label("Create folder", systemImage: "folder.badge.plus")
                        .font(SecretaryTheme.Typography.caption)
                }
                .buttonStyle(.bordered)
                .disabled(newCategoryName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            } header: {
                Text("Categories")
            }

            Section {
                HStack {
                    Text("Version")
                        .foregroundStyle(SecretaryTheme.textSecondary)
                    Spacer()
                    Text(SecretaryCoreInfo.version)
                        .font(SecretaryTheme.Typography.metadataMono)
                        .foregroundStyle(SecretaryTheme.textTertiary)
                }
                .font(SecretaryTheme.Typography.caption)
            }
        }
        .formStyle(.grouped)
        .padding(SecretaryTheme.spacingSM)
    }

    private var automationSections: some View {
        Group {
            Section {
                Toggle("File documents automatically", isOn: $automation.autoFile)
                Toggle("Keep emails without attachments", isOn: $automation.importEmailText)
                #if os(macOS)
                Toggle("Open Secretary at login", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, enabled in setLaunchAtLogin(enabled) }
                if let launchAtLoginError {
                    Text(launchAtLoginError)
                        .font(SecretaryTheme.Typography.metadata)
                        .foregroundStyle(SecretaryTheme.warn)
                }
                #endif
            } header: {
                Text("Automatic filing")
            } footer: {
                Text("New mail and files are only picked up while Secretary is running. Unclear documents stay in the Inbox, and every automatic move can be undone.")
                    .font(SecretaryTheme.Typography.metadata)
                    .foregroundStyle(SecretaryTheme.textTertiary)
            }

            Section {
                TextField("Company name", text: $automation.companyName, prompt: Text("Voorbeeld BV"))
                    .autocorrectionDisabled()
                TextField("VAT / company number", text: $automation.companyNumber, prompt: Text("BE 0123.456.789"))
                    .autocorrectionDisabled()
                Button("Save") { saveAutomation() }
                    .buttonStyle(.bordered)
                    .disabled(automation == store.automation)
            } header: {
                Text("Your company")
            } footer: {
                Text("Documents that name your company go to Business, everything else to Personal. Separate several names or numbers with commas.")
                    .font(SecretaryTheme.Typography.metadata)
                    .foregroundStyle(SecretaryTheme.textTertiary)
            }
        }
        .font(SecretaryTheme.Typography.bodySecondary)
    }

    /// Saves, then looks at the Inbox again: knowing the company settles many documents.
    private func saveAutomation() {
        store.updateAutomation(automation)
        if automation.autoFile {
            Task { await store.fileInbox() }
        }
    }

    #if os(macOS)
    private func setLaunchAtLogin(_ enabled: Bool) {
        guard enabled != (SMAppService.mainApp.status == .enabled) else { return }
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            launchAtLoginError = nil
        } catch {
            launchAtLoginError = error.localizedDescription
            launchAtLogin = SMAppService.mainApp.status == .enabled
        }
    }
    #endif

    private var intakeTab: some View {
        Form {
            automationSections
            Section {
                VStack(alignment: .leading, spacing: SecretaryTheme.spacingSM) {
                    Text("Put PDFs or photos in the Drop folder. Secretary picks them up when the app opens and every few minutes while it runs.")
                        .font(SecretaryTheme.Typography.caption)
                        .foregroundStyle(SecretaryTheme.textSecondary)
                    
                    HStack(spacing: SecretaryTheme.spacingSM) {
                        #if os(macOS)
                        Button {
                            store.revealDropFolder()
                        } label: {
                            Label("Open in Finder", systemImage: "folder")
                                .font(SecretaryTheme.Typography.caption)
                        }
                        .buttonStyle(.bordered)
                        #endif
                        
                        Button {
                            Task { await store.scanDropFolder() }
                        } label: {
                            Label("Scan now", systemImage: "arrow.down.doc")
                                .font(SecretaryTheme.Typography.caption)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(SecretaryTheme.accent)
                    }
                }
            } header: {
                Text("Drop folder")
            }
        }
        .formStyle(.grouped)
        .padding(SecretaryTheme.spacingSM)
        .onAppear { automation = store.automation }
        .onChange(of: automation.autoFile) { _, _ in store.updateAutomation(savedToggles) }
        .onChange(of: automation.importEmailText) { _, _ in store.updateAutomation(savedToggles) }
    }

    /// Switches apply at once. Half-typed company details wait for Save.
    private var savedToggles: AutomationSettings {
        var settings = store.automation
        settings.autoFile = automation.autoFile
        settings.importEmailText = automation.importEmailText
        return settings
    }

    private var mailboxTab: some View {
        Form {
            Section {
                Text("Forward documents to a dedicated AgentMail address. Secretary reads new mail every few minutes and files the attachments. Emails without an attachment are kept as text.")
                    .font(SecretaryTheme.Typography.caption)
                    .foregroundStyle(SecretaryTheme.textSecondary)
                Text("Mac: Secretary → Settings… (⌘,) → Mailbox / AgentMail → paste API key. iOS: Sidebar → Settings → Mailbox / AgentMail.")
                    .font(SecretaryTheme.Typography.metadata)
                    .foregroundStyle(SecretaryTheme.textTertiary)
            }
            
            Section {
                Group {
                    if showAPIKey {
                        TextField("AgentMail API key", text: $apiKey)
                    } else {
                        SecureField("AgentMail API key", text: $apiKey)
                    }
                }
                .font(SecretaryTheme.Typography.bodySecondary)
                .textContentType(.password)
                .autocorrectionDisabled()
                #if os(iOS)
                .textInputAutocapitalization(.never)
                #endif

                HStack(spacing: SecretaryTheme.spacingSM) {
                    Toggle("Show key", isOn: $showAPIKey)
                        .font(SecretaryTheme.Typography.caption)
                        .toggleStyle(.switch)
                    Button("Paste") {
                        pasteAPIKey()
                    }
                    .buttonStyle(.bordered)
                    .font(SecretaryTheme.Typography.caption)
                }

                HStack(spacing: SecretaryTheme.spacingSM) {
                    Button {
                        saveAPIKey()
                    } label: {
                        Label("Save key", systemImage: "checkmark")
                            .font(SecretaryTheme.Typography.captionMedium)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(SecretaryTheme.accent)
                    .disabled(apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                    if keyIsStored {
                        Button(role: .destructive) {
                            clearAPIKey()
                        } label: {
                            Label("Clear", systemImage: "xmark")
                                .font(SecretaryTheme.Typography.captionMedium)
                        }
                        .buttonStyle(.bordered)
                    }
                }

                if apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    HStack(spacing: SecretaryTheme.spacingSM) {
                        Image(systemName: "key")
                            .foregroundStyle(SecretaryTheme.accent)
                        Text("Get an API key at agentmail.to, then Paste and Save.")
                    }
                    .font(SecretaryTheme.Typography.caption)
                    .foregroundStyle(SecretaryTheme.textTertiary)
                } else if keyIsStored {
                    Text("Key is stored in the Keychain.")
                        .font(SecretaryTheme.Typography.metadata)
                        .foregroundStyle(SecretaryTheme.success)
                }
            } header: {
                Text("API Key")
            }
            
            Section {
                if !keyIsStored {
                    HStack(spacing: SecretaryTheme.spacingSM) {
                        Image(systemName: "info.circle")
                            .foregroundStyle(SecretaryTheme.textTertiary)
                        Text("Add an API key first")
                    }
                    .font(SecretaryTheme.Typography.caption)
                    .foregroundStyle(SecretaryTheme.textTertiary)
                } else if isLoadingInboxes {
                    HStack(spacing: SecretaryTheme.spacingSM) {
                        ProgressView()
                            .controlSize(.small)
                        Text("Loading inboxes…")
                            .font(SecretaryTheme.Typography.caption)
                            .foregroundStyle(SecretaryTheme.textTertiary)
                    }
                } else if availableInboxes.isEmpty {
                    TextField("New inbox username", text: $mailboxUsername)
                        .font(SecretaryTheme.Typography.bodySecondary)
                        .autocorrectionDisabled()
                    #if os(iOS)
                        .textInputAutocapitalization(.never)
                    #endif
                    
                    HStack(spacing: SecretaryTheme.spacingSM) {
                        Button {
                            Task { await createInbox() }
                        } label: {
                            Label("Create inbox", systemImage: "plus")
                                .font(SecretaryTheme.Typography.captionMedium)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(SecretaryTheme.accent)
                        .disabled(mailboxUsername.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        
                        Button {
                            Task { await loadInboxes() }
                        } label: {
                            Label("Refresh", systemImage: "arrow.clockwise")
                                .font(SecretaryTheme.Typography.captionMedium)
                        }
                        .buttonStyle(.bordered)
                    }
                } else {
                    Picker("Select inbox", selection: $selectedInboxId) {
                        Text("None").tag("")
                        ForEach(availableInboxes, id: \.inboxId) { inbox in
                            Text(inbox.email ?? inbox.inboxId)
                                .tag(inbox.inboxId)
                        }
                    }
                    .font(SecretaryTheme.Typography.caption)
                    .onChange(of: selectedInboxId) { _, newValue in
                        selectInbox(newValue)
                    }
                    
                    if let email = MailboxSettings.inboxEmail, !email.isEmpty {
                        HStack {
                            Text("Active address")
                                .font(SecretaryTheme.Typography.caption)
                                .foregroundStyle(SecretaryTheme.textSecondary)
                            Spacer()
                            Text(email)
                                .textSelection(.enabled)
                                .font(SecretaryTheme.Typography.metadataMono)
                                .foregroundStyle(SecretaryTheme.accent)
                        }
                    }
                    
                    HStack(spacing: SecretaryTheme.spacingSM) {
                        TextField("Or create new", text: $mailboxUsername)
                            .font(SecretaryTheme.Typography.caption)
                            .autocorrectionDisabled()
                        #if os(iOS)
                            .textInputAutocapitalization(.never)
                        #endif
                        
                        Button {
                            Task { await createInbox() }
                        } label: {
                            Text("Create")
                                .font(SecretaryTheme.Typography.captionMedium)
                        }
                        .buttonStyle(.bordered)
                        .disabled(mailboxUsername.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                    
                    Button {
                        Task { await loadInboxes() }
                    } label: {
                        Label("Refresh list", systemImage: "arrow.clockwise")
                            .font(SecretaryTheme.Typography.caption)
                    }
                    .buttonStyle(.bordered)
                }
            } header: {
                Text("Inbox")
            }
            
            Section {
                if !MailboxSettings.isConfigured {
                    HStack(spacing: SecretaryTheme.spacingSM) {
                        Image(systemName: "info.circle")
                            .foregroundStyle(SecretaryTheme.textTertiary)
                        Text("Configure API key and inbox first")
                    }
                    .font(SecretaryTheme.Typography.caption)
                    .foregroundStyle(SecretaryTheme.textTertiary)
                } else {
                    Button {
                        Task { await fetchMailAttachments() }
                    } label: {
                        HStack(spacing: SecretaryTheme.spacingSM) {
                            if isFetchingMail {
                                ProgressView()
                                    .controlSize(.small)
                            } else {
                                Image(systemName: "arrow.down.doc")
                            }
                            Text("Check mail now")
                        }
                        .font(SecretaryTheme.Typography.captionMedium)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(SecretaryTheme.accent)
                    .disabled(isFetchingMail)
                    
                    if let result = store.lastMailIngestResult {
                        VStack(alignment: .leading, spacing: SecretaryTheme.spacingSM) {
                            resultRow(
                                count: result.imported,
                                icon: "checkmark.circle.fill",
                                label: "imported",
                                color: SecretaryTheme.success
                            )
                            
                            if result.skippedDuplicate > 0 {
                                resultRow(
                                    count: result.skippedDuplicate,
                                    icon: "doc.on.doc",
                                    label: "skipped (duplicate)",
                                    color: SecretaryTheme.warn
                                )
                            }
                            
                            if result.skippedUnsupported > 0 {
                                resultRow(
                                    count: result.skippedUnsupported,
                                    icon: "xmark.circle",
                                    label: "skipped (unsupported)",
                                    color: SecretaryTheme.textTertiary
                                )
                            }
                            
                            if !result.errors.isEmpty {
                                resultRow(
                                    count: result.errors.count,
                                    icon: "exclamationmark.triangle.fill",
                                    label: "error(s)",
                                    color: .red
                                )
                            }
                        }
                        .padding(.top, SecretaryTheme.spacingXS)
                    }
                }
            } header: {
                Text("New mail")
            }
            
            if let error = mailboxError {
                Section {
                    StatusBanner(message: error, style: .error)
                }
            }
            
            if let success = mailboxSuccess {
                Section {
                    StatusBanner(message: success, style: .success)
                }
            }
        }
        .formStyle(.grouped)
        .padding(SecretaryTheme.spacingSM)
        .onAppear {
            if keyIsStored && availableInboxes.isEmpty {
                Task { await loadInboxes() }
            }
        }
    }
    
    private func resultRow(count: Int, icon: String, label: String, color: Color) -> some View {
        HStack(spacing: SecretaryTheme.spacingSM) {
            Image(systemName: icon)
                .foregroundStyle(color)
            Text("\(count)")
                .font(SecretaryTheme.Typography.captionMedium)
                .foregroundStyle(SecretaryTheme.textPrimary)
            Text(label)
                .font(SecretaryTheme.Typography.caption)
                .foregroundStyle(SecretaryTheme.textTertiary)
        }
        .font(SecretaryTheme.Typography.caption)
    }
    
    private func pasteAPIKey() {
        #if os(macOS)
        let pasted = NSPasteboard.general.string(forType: .string)
        #else
        let pasted = UIPasteboard.general.string
        #endif
        guard let pasted else { return }
        apiKey = pasted.trimmingCharacters(in: .whitespacesAndNewlines)
        showAPIKey = true
    }

    private func saveAPIKey() {
        let trimmed = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        do {
            try MailboxSettings.storeAPIKey(trimmed)
            guard MailboxSettings.apiKey == trimmed else {
                throw KeychainError.roundTripFailed
            }
            keyIsStored = true
            mailboxError = nil
            mailboxSuccess = "API key saved and verified in Keychain"
            store.refreshMailboxStatus()
            Task { await loadInboxes() }
        } catch {
            keyIsStored = MailboxSettings.apiKey != nil
            mailboxSuccess = nil
            mailboxError = error.localizedDescription
        }
    }
    
    private func clearAPIKey() {
        MailboxSettings.clearAPIKey()
        MailboxSettings.inboxId = nil
        MailboxSettings.inboxEmail = nil
        apiKey = ""
        keyIsStored = false
        availableInboxes = []
        selectedInboxId = ""
        mailboxError = nil
        mailboxSuccess = "API key cleared"
        store.refreshMailboxStatus()
    }
    
    private func loadInboxes() async {
        guard let key = MailboxSettings.apiKey else { return }
        isLoadingInboxes = true
        mailboxError = nil
        defer { isLoadingInboxes = false }
        
        do {
            let client = AgentMailClient(apiKey: key)
            availableInboxes = try await client.listInboxes()
            if let currentId = MailboxSettings.inboxId,
               availableInboxes.contains(where: { $0.inboxId == currentId }) {
                selectedInboxId = currentId
            } else if let first = availableInboxes.first {
                selectInbox(first.inboxId)
            }
        } catch {
            mailboxError = error.localizedDescription
        }
    }
    
    private func selectInbox(_ inboxId: String) {
        guard !inboxId.isEmpty else {
            MailboxSettings.inboxId = nil
            MailboxSettings.inboxEmail = nil
            return
        }
        if let inbox = availableInboxes.first(where: { $0.inboxId == inboxId }) {
            MailboxSettings.inboxId = inbox.inboxId
            MailboxSettings.inboxEmail = inbox.email
            mailboxSuccess = "Inbox selected: \(inbox.email ?? inbox.inboxId)"
            store.refreshMailboxStatus()
        }
    }
    
    private func createInbox() async {
        guard let key = MailboxSettings.apiKey else { return }
        let username = mailboxUsername.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !username.isEmpty else { return }
        
        isLoadingInboxes = true
        mailboxError = nil
        defer { isLoadingInboxes = false }
        
        do {
            let client = AgentMailClient(apiKey: key)
            let inbox = try await client.createInbox(username: username, clientId: "secretary-v1")
            MailboxSettings.inboxId = inbox.inboxId
            MailboxSettings.inboxEmail = inbox.email
            mailboxSuccess = "Created inbox: \(inbox.email ?? inbox.inboxId)"
            store.refreshMailboxStatus()
            await loadInboxes()
            selectedInboxId = inbox.inboxId
        } catch {
            mailboxError = error.localizedDescription
        }
    }
    
    private func fetchMailAttachments() async {
        isFetchingMail = true
        mailboxError = nil
        mailboxSuccess = nil
        defer { isFetchingMail = false }
        
        await store.checkMailbox()
        
        if let result = store.lastMailIngestResult {
            if result.hasErrors {
                mailboxError = result.errors.first
            } else if result.imported > 0 {
                mailboxSuccess = result.summary
            }
        }
    }
}
