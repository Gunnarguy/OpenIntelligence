//
//  ChatComposerV2.swift
//  OpenIntelligence
//
//  Modern composer with glass morphism, action buttons, and fluid animations
//

import SwiftUI
import UniformTypeIdentifiers

#if os(iOS)
    import PhotosUI
#endif

struct ChatComposerV2: View {
    let isProcessing: Bool
    let onSend: (String) -> Void
    let onStop: (() -> Void)?
    let onAttach: (([URL]) -> Void)?

    /// Combined send with attachments - processes attachments BEFORE sending query
    /// If provided, this is used instead of separate onAttach + onSend calls
    let onSendWithAttachments: ((String, [URL]) -> Void)?

    /// Callback for Vision Capture (advanced camera with live OCR)
    var onVisionCapture: (() -> Void)? = nil

    /// The previous answer's text is complete and only its checks are still running.
    ///
    /// The field unlocks so the next question can be written, and a typed question can be sent:
    /// `ChatScreen` finishes the previous answer first, with its sources. With nothing typed the
    /// button still reads as Stop, which also finishes that answer rather than discarding it.
    var isCheckingAnswer: Bool = false

    /// Text handed over from outside the chat, placed in the field once and not sent (5.7).
    var draft: ComposerDraft? = nil

    /// Says, in the chat's own notice, that something the person chose was not added.
    var onProblem: ((String) -> Void)? = nil

    /// The question sent when files are attached and nothing is typed. It only means something with the files.
    static let attachmentsOnlyQuestion = "Analyze the attached content and summarize the key information."

    @State private var inputText: String = ""
    @State private var appliedDraftID: UUID?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// The field's hint. At accessibility text sizes it is one word, because the longer one was cut to "Ask any..."
    /// (5.7).
    private var hint: LocalizedStringKey {
        dynamicTypeSize.isAccessibilitySize ? "Ask..." : "Ask anything..."
    }

    /// Speaking a question into the field (5.7).
    @StateObject private var dictation = VoiceDictation()
    /// What the field held when dictation started; the spoken words go after it.
    @State private var textBeforeDictation = ""
    @FocusState private var isInputFocused: Bool
    @State private var textHeight: CGFloat = 40

    // Attachment state
    @State private var pendingAttachments: [ChatAttachment] = []
    @State private var showDocumentPicker = false
    @State private var showPhotoPicker = false
    @State private var showCamera = false

    private var isCameraAvailable: Bool {
        #if os(iOS)
            UIImagePickerController.isSourceTypeAvailable(.camera)
        #else
            false
        #endif
    }

    private var canSend: Bool {
        let hasText = !inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let hasAttachments = !pendingAttachments.isEmpty
        if isProcessing {
            // Attachments are processed before a query, which cannot overlap one, so only a
            // typed question goes while an answer is being checked.
            return isCheckingAnswer && hasText && !hasAttachments
        }
        return hasText || hasAttachments
    }

    /// The button stops the answer in progress, unless the answer is only being checked and a
    /// question is ready to send.
    private var showsStop: Bool {
        isProcessing && !canSend
    }

    var body: some View {
        VStack(spacing: 0) {
            // Attachment preview row
            if !pendingAttachments.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: DSSpacing.sm) {
                        ForEach(pendingAttachments) { attachment in
                            AttachmentPreviewChip(attachment: attachment) {
                                withAnimation(DSAnimations.snappySpring) {
                                    pendingAttachments.removeAll { $0.id == attachment.id }
                                }
                                ChatAttachmentFiles.remove([attachment.url])
                                DSHaptics.light()
                            }
                            .transition(
                                .asymmetric(
                                    insertion: .scale.combined(with: .opacity),
                                    removal: .scale.combined(with: .opacity)
                                ))
                        }
                    }
                    .padding(.horizontal, DSSpacing.lg)
                    .padding(.vertical, DSSpacing.sm)
                }
                .background(Color.primary.opacity(0.02))
            }

            // Subtle top divider
            Rectangle()
                .fill(Color.primary.opacity(0.06))
                .frame(height: 0.5)

            HStack(alignment: .bottom, spacing: DSSpacing.md) {
                // Text input with glass effect
                // The microphone and the paperclip are 44 points square, Apple's default control size on
                // iPhone and iPad (Human Interface Guidelines, Accessibility) and the size of the send
                // button, so they sit edge to edge (5.7, accessibility audit).
                HStack(alignment: .bottom, spacing: 0) {
                    TextField(hint, text: $inputText, axis: .vertical)
                        .lineLimit(1...8)
                        .font(.body)
                        .focused($isInputFocused)
                        .disabled(isProcessing && !isCheckingAnswer)
                        .writingToolsBehavior(.complete)
                        .padding(.vertical, DSSpacing.md)
                        .padding(.leading, DSSpacing.lg)
                        .tour(.keyboard, in: Tour.chat)

                    // Dictation: the words go into the field as they are recognised, unsent (5.7).
                    // On the Mac the sandbox and the hardened runtime let the app use the microphone
                    // through `com.apple.security.device.audio-input` in the entitlements file.
                    if !isProcessing || isCheckingAnswer {
                        Button {
                            toggleDictation()
                        } label: {
                            Image(systemName: dictation.phase == .listening ? "mic.fill" : "mic")
                                .scaledFont(size: 18, weight: .medium)
                                .foregroundStyle(dictation.phase == .listening ? Color.red : DSColors.accent)
                                .symbolEffect(.pulse, isActive: dictation.phase != .idle)
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(dictation.phase == .preparing)
                        .accessibilityLabel(dictation.phase == .listening ? "Stop dictation" : "Dictate a question")
                        .tour(.dictation, in: Tour.chat)
                    }

                    // Attachment button with menu
                    if !isProcessing {
                        AttachmentMenuButton(
                            onSelectDocument: {
                                Tour.used(.attach)
                                #if os(macOS)
                                    // The open panel over the window, not a blank sheet holding it (5.8 Mac redesign).
                                    ExtendedDocumentPicker.presentPanel { handlePickedDocuments($0) }
                                #else
                                    showDocumentPicker = true
                                #endif
                                DSHaptics.selection()
                            },
                            onSelectPhoto: {
                                Tour.used(.attach)
                                #if os(macOS)
                                    MacAttachmentPanel.present(contentTypes: [.image]) { urls in
                                        if !urls.isEmpty { handlePickedFiles(urls, type: .photo) }
                                    }
                                #else
                                    showPhotoPicker = true
                                #endif
                                DSHaptics.selection()
                            },
                            onTakePhoto: {
                                Tour.used(.attach)
                                showCamera = true
                                DSHaptics.selection()
                            },
                            onVisionCapture: onVisionCapture,
                            isCameraAvailable: isCameraAvailable
                        )
                        .tour(.attach, in: Tour.chat)
                    }
                }
                // The input is a control, so Liquid Glass (5.8, 2026-11-16; was `.ultraThinMaterial`), with the accent edge
                // kept while it has focus.
                .glassEffect(
                    .regular.interactive(), in: RoundedRectangle(cornerRadius: DSCorners.sheet, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: DSCorners.sheet, style: .continuous)
                        .strokeBorder(DSColors.accent.opacity(isInputFocused ? 0.4 : 0), lineWidth: 1)
                )
                .animation(DSAnimations.fastEase, value: isInputFocused)

                // Send / Stop button
                Button(action: showsStop ? (onStop ?? {}) : send) {
                    ZStack {
                        Circle()
                            .fill(buttonBackground)
                            .frame(width: 44, height: 44)

                        if showsStop {
                            // Stop icon
                            RoundedRectangle(cornerRadius: DSCorners.chip, style: .continuous)
                                .fill(.white)
                                .frame(width: 14, height: 14)
                        } else {
                            // Send arrow
                            Image(systemName: "arrow.up")
                                .scaledFont(size: 18, weight: .semibold)
                                .foregroundStyle(.white)
                        }
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(showsStop ? "Stop" : "Send")
                // The symbol's name, which the UI tests find this button by.
                .accessibilityIdentifier("arrow.up")
                .disabled(!canSend && !isProcessing)
                .scaleEffect(canSend || isProcessing ? 1.0 : 0.9)
                .animation(DSAnimations.snappySpring, value: canSend)
                .animation(DSAnimations.snappySpring, value: isProcessing)
            }
            .padding(.horizontal, DSSpacing.lg)
            .padding(.vertical, DSSpacing.md)
        }
        // No material behind the bar any more: the input's glass is the surface, and glass does not sit on glass.
        .onSubmit(send)
        .alert(
            "Dictation",
            isPresented: Binding(get: { dictation.problem != nil }, set: { if !$0 { dictation.problem = nil } })
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(dictation.problem?.message ?? "")
        }
        .onDisappear {
            if dictation.phase != .idle { Task { await dictation.stop() } }
        }
        .onChange(of: draft, initial: true) { _, draft in
            guard let draft, draft.id != appliedDraftID else { return }
            appliedDraftID = draft.id
            isInputFocused = true
            // An empty draft only puts the cursor in the field (Ask a Follow-up).
            guard !draft.text.isEmpty else { return }
            let fieldIsInUse =
                !inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !pendingAttachments.isEmpty
            guard fieldIsInUse else {
                inputText = draft.text
                // A question typed in the menu bar is sent; while an answer is still being written
                // it waits in the field, as a typed one would (`canSend`).
                if draft.sendsAtOnce { send() }
                return
            }
            // What the person has in the field already stays there, with its attachments: a
            // question from the menu bar goes on its own when one can go now, and otherwise, like
            // text from the Services menu, it is added below what is there.
            if draft.sendsAtOnce, !isProcessing || isCheckingAnswer {
                sendAlone(draft.text)
            } else {
                inputText = inputText.trimmingCharacters(in: .whitespacesAndNewlines) + "\n\n" + draft.text
            }
        }
        .sheet(isPresented: $showDocumentPicker) {
            ExtendedDocumentPicker { handlePickedDocuments($0) }
        }
        .sheet(isPresented: $showPhotoPicker) {
            PhotoPicker { urls, missed in
                handlePickedFiles(urls, type: .photo)
                if missed > 0 {
                    onProblem?(missed == 1 ? "1 photo couldn't be added" : "\(missed) photos couldn't be added")
                }
            }
        }
        #if os(iOS)
            .fullScreenCover(isPresented: $showCamera) {
                CameraPicker { url in
                    if let url = url {
                        handlePickedFiles([url], type: .camera)
                    }
                }
                .ignoresSafeArea()
            }
        #else
            .sheet(isPresented: $showCamera) {
                CameraPicker { url in
                    if let url = url {
                        handlePickedFiles([url], type: .camera)
                    }
                }
            }
        #endif
    }

    private var buttonBackground: some ShapeStyle {
        if showsStop {
            return AnyShapeStyle(Color.red.opacity(0.9))
        } else if canSend {
            return AnyShapeStyle(DSColors.accent)
        } else {
            return AnyShapeStyle(Color.secondary.opacity(0.3))
        }
    }

    private func handlePickedDocuments(_ picked: ImportedFileStaging.Staged) {
        handlePickedFiles(picked.files, type: .document)
        if !picked.failures.isEmpty { onProblem?(picked.shortfall(folderLimit: 500).joined(separator: "\n")) }
    }

    private func handlePickedFiles(_ urls: [URL], type: ChatAttachment.AttachmentType) {
        guard !urls.isEmpty else { return }
        for url in urls {
            let thumbnail = generateThumbnail(for: url)
            let attachment = ChatAttachment(url: url, type: type, thumbnail: thumbnail)
            withAnimation(DSAnimations.snappySpring) {
                pendingAttachments.append(attachment)
            }
        }
        DSHaptics.success()
    }

    private func toggleDictation() {
        if dictation.phase == .idle {
            Tour.used(.dictation)
            textBeforeDictation = inputText
            dictation.onText = { spoken in
                inputText = VoiceDictation.joined(textBeforeDictation, spoken)
            }
            DSHaptics.selection()
            Task { await dictation.start() }
        } else {
            Task { await dictation.stop() }
        }
    }

    /// Sends `text` by itself, leaving the field and its attachments as they are.
    private func sendAlone(_ text: String) {
        if let onSendWithAttachments {
            onSendWithAttachments(text, [])
        } else {
            onSend(text)
        }
    }

    private func send() {
        // Return in the field reaches here too, and the field is now editable while an answer is
        // being checked, so the button's own rule has to hold for the keyboard as well.
        guard canSend else { return }
        Tour.used(.composer)
        // Sending ends dictation; the question sent is what the field holds now.
        if dictation.phase != .idle {
            dictation.onText = nil
            Task { await dictation.stop() }
        }
        let query = inputText.trimmingCharacters(in: .whitespacesAndNewlines)
        let urls = pendingAttachments.map { $0.url }
        let hasAttachments = !urls.isEmpty

        // Determine the final query text
        let finalQuery: String
        if !query.isEmpty {
            finalQuery = query
        } else if hasAttachments {
            // Default prompt when only attachments are provided
            finalQuery = Self.attachmentsOnlyQuestion
        } else {
            return  // Nothing to send
        }

        // Use combined callback if available (preferred - waits for attachments)
        if let onSendWithAttachments = onSendWithAttachments {
            onSendWithAttachments(finalQuery, urls)
        } else {
            // Legacy path: fire attachments separately (race condition prone)
            if hasAttachments {
                onAttach?(urls)
            }
            onSend(finalQuery)
        }

        // Clear state
        pendingAttachments.removeAll()
        inputText = ""
        isInputFocused = false
        DSHaptics.selection()
    }
}

// MARK: - Convenience initializers

extension ChatComposerV2 {
    /// Legacy initializer for backward compatibility (no attachment support)
    init(isProcessing: Bool, onSend: @escaping (String) -> Void, onStop: (() -> Void)?) {
        self.isProcessing = isProcessing
        self.onSend = onSend
        self.onStop = onStop
        self.onAttach = nil
        self.onSendWithAttachments = nil
    }

    /// Standard initializer with separate attachment handling (legacy)
    init(
        isProcessing: Bool,
        onSend: @escaping (String) -> Void,
        onStop: (() -> Void)?,
        onAttach: (([URL]) -> Void)?
    ) {
        self.isProcessing = isProcessing
        self.onSend = onSend
        self.onStop = onStop
        self.onAttach = onAttach
        self.onSendWithAttachments = nil
    }

    /// Preferred initializer: combined send with attachments (waits for processing)
    init(
        isProcessing: Bool,
        onSend: @escaping (String) -> Void,
        onStop: (() -> Void)?,
        onSendWithAttachments: @escaping (String, [URL]) -> Void
    ) {
        self.isProcessing = isProcessing
        self.onSend = onSend
        self.onStop = onStop
        self.onAttach = nil
        self.onSendWithAttachments = onSendWithAttachments
    }
}

#Preview {
    VStack {
        Spacer()
        ChatComposerV2(
            isProcessing: false,
            onSend: { _ in },
            onStop: nil,
            onSendWithAttachments: { query, urls in
                print("Query: \(query), Attachments: \(urls.count)")
            }
        )
    }
    .background(DSColors.background)
}

/// Text handed to the chat from outside it: the Mac's Services menu and menu bar (5.7).
struct ComposerDraft: Equatable {
    let id = UUID()
    let text: String
    /// Sent as it arrives, where `canSend` allows, instead of waiting in the field.
    var sendsAtOnce = false
}
