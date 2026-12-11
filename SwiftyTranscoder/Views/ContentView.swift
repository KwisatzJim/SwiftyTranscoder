import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    private enum WizardStep: Int, CaseIterable {
        case choose
        case review
        case plan
        case convert

        var title: String {
            switch self {
            case .choose: "Choose"
            case .review: "Review"
            case .plan: "Plan"
            case .convert: "Convert"
            }
        }
    }

    @StateObject private var conversionController = VideoConversionController()
    @State private var keepRestorationProgress = false
    @StateObject private var restorationController = FullVideoRestorationController()
    @StateObject private var restorationBatchController = RestorationBatchController()
    @State private var wizardStep = WizardStep.choose
    @State private var technicalDetailsExpanded = false
    @State private var isChoosingSource = false
    @State private var isDropTargeted = false
    @State private var sourceQueue: [URL] = []
    @State private var currentQueueIndex = 0
    @State private var approvedPlans: [Int: ApprovedConversion] = [:]
    @State private var completedQueueIndexes: Set<Int> = []
    @State private var isBatchReady = false
    @State private var isBatchRunning = false
    @State private var selectedSource: URL?
    @State private var inspection: MediaInspection?
    @State private var isInspecting = false
    @State private var inspectionRequestID = UUID()
    @State private var inspectionTask: Task<Void, Never>?
    @State private var selectionError: String?
    @State private var notificationError: String?
    @State private var queueIndexPendingRemoval: Int?
    @State private var forceReencode = false
    @State private var outputResolution: OutputResolution = .original
    @State private var removeAudio = false
    @State private var gainEnabled = true
    @State private var aacStereoEnabled = false
    @State private var colorSelection = ColorSelection.needsConfirmation
    @State private var colorConfirmationIdentity: ColorConfirmationIdentity?
    @State private var hasSavedColorConfirmation = false
    @State private var subtitleSelection = SubtitleSelection.needsChoice
    @State private var outputURL: URL?
    @State private var isRestorationPreviewActive = false
    @State private var restorationEnabled = false
    @State private var restorationMethod: RestorationMethod = .realESRGANX2Plus
    @AppStorage("preferredRestorationMethod") private var preferredRestorationMethod = RestorationMethod.realESRGANX2Plus.rawValue
    @AppStorage("savedOutputFolderPath") private var savedOutputFolderPath = ""
    @AppStorage("defaultGainEnabled") private var defaultGainEnabled = true
    @AppStorage("defaultAACStereoEnabled") private var defaultAACStereoEnabled = false
    @AppStorage("defaultSubtitleMode") private var defaultSubtitleMode = "recommended"
    @AppStorage("batchNotificationsEnabled") private var batchNotificationsEnabled = false

    private static let sourceTypes: [UTType] = [
        UTType(filenameExtension: "mkv") ?? .data,
        .mpeg4Movie,
        .quickTimeMovie
    ]

    var body: some View {
        ScrollViewReader { scrollProxy in
            ScrollView {
                VStack(spacing: 16) {
                    wizardHeader
                        .id("wizardTop")

                    Group {
                        switch wizardStep {
                        case .choose:
                            chooseStep
                        case .review:
                            reviewStep
                        case .plan:
                            planStep
                        case .convert:
                            convertStep
                        }
                    }
                    .id(wizardStep)
                    .transition(.opacity)
                }
                .padding(32)
                .frame(maxWidth: .infinity)
                .animation(.easeInOut(duration: 0.15), value: wizardStep)
            }
            .onChange(of: wizardStep) { _, _ in
                scrollProxy.scrollTo("wizardTop", anchor: .top)
            }
        }
        .frame(minWidth: 820, minHeight: 620)
        .fileImporter(
            isPresented: $isChoosingSource,
            allowedContentTypes: Self.sourceTypes,
            allowsMultipleSelection: true
        ) { result in
            handleSelection(result)
        }
        .alert(
            "Couldn’t Select Video",
            isPresented: Binding(
                get: { selectionError != nil },
                set: { if !$0 { selectionError = nil } }
            )
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(selectionError ?? "The file could not be selected.")
        }
        .alert(
            "Batch Notifications Unavailable",
            isPresented: Binding(
                get: { notificationError != nil },
                set: { if !$0 { notificationError = nil } }
            )
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(notificationError ?? "Notifications could not be enabled.")
        }
        .confirmationDialog(
            "Remove this video from the batch?",
            isPresented: Binding(
                get: { queueIndexPendingRemoval != nil },
                set: { if !$0 { queueIndexPendingRemoval = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Remove from Batch", role: .destructive) {
                if let index = queueIndexPendingRemoval {
                    removeQueueItem(at: index)
                }
                queueIndexPendingRemoval = nil
            }
            Button("Keep Video", role: .cancel) {
                queueIndexPendingRemoval = nil
            }
        } message: {
            Text(queueRemovalMessage)
        }
        .onDisappear(perform: cancelInspection)
        .onChange(of: conversionController.phase) { _, phase in
            handleConversionPhaseChange(phase)
        }
        .onChange(of: restorationBatchController.snapshot) { _, snapshot in
            handleRestorationBatchChange(snapshot)
        }
    }

    private var wizardHeader: some View {
        VStack(spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: "film.stack")
                    .font(.system(size: 32, weight: .light))
                    .foregroundStyle(.tint)

                Text("SwiftyTranscoder")
                    .font(.largeTitle.bold())
            }

            HStack(spacing: 8) {
                ForEach(WizardStep.allCases, id: \.rawValue) { step in
                    Label(step.title, systemImage: wizardIcon(for: step))
                        .font(.callout.weight(step == wizardStep ? .semibold : .regular))
                        .foregroundStyle(step.rawValue <= wizardStep.rawValue ? Color.accentColor : Color.secondary)

                    if step != WizardStep.allCases.last {
                        Image(systemName: "chevron.right")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                }
            }
        }
        .multilineTextAlignment(.center)
    }

    private func wizardIcon(for step: WizardStep) -> String {
        if step.rawValue < wizardStep.rawValue { return "checkmark.circle.fill" }
        if step == wizardStep { return "circle.inset.filled" }
        return "circle"
    }

    private var chooseStep: some View {
        VStack(spacing: 18) {
            Text(selectedSource == nil
                ? "Choose one or more MKV, MP4, M4V, or MOV files to begin. Sources will only be read."
                : "Choose a replacement selection, or return to the videos already loaded."
            )
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)

            HStack {
                if selectedSource != nil {
                    Button(returnToSelectionTitle, systemImage: "arrow.left") {
                        wizardStep = .review
                    }
                }

                Button(selectedSource == nil ? "Choose Videos…" : "Choose Different Videos…", systemImage: "folder") {
                    isChoosingSource = true
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)

                Button("Choose Folder…", systemImage: "folder.badge.plus") {
                    chooseSourceFolder()
                }
            }
            Text("Folder selection loads MKV, MP4, M4V, and MOV files directly inside the folder, in filename order. Subfolders are not included. A new selection replaces the current queue.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 560)
        }
        .padding(.vertical, 28)
        .frame(maxWidth: .infinity)
        .background(isDropTargeted ? Color.accentColor.opacity(0.08) : Color.clear)
        .overlay {
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(isDropTargeted ? Color.accentColor : Color.secondary.opacity(0.3), style: StrokeStyle(lineWidth: 2, dash: [6]))
        }
        .overlay(alignment: .bottom) {
            Text("Drop videos or folders here")
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(6)
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard !isBatchRunning, !isInspecting, !isRestorationPreviewActive else { return false }
            do {
                let videos = try SourceFolderImport.videos(fromDroppedURLs: urls)
                guard !videos.isEmpty else {
                    selectionError = "No supported MKV, MP4, M4V, or MOV files were found in this drop. Subfolders and symbolic links are excluded."
                    return false
                }
                handleSelection(.success(videos))
                return true
            } catch {
                selectionError = "Could not read the dropped selection: \(error.localizedDescription)"
                return false
            }
        } isTargeted: { isDropTargeted = $0 }
    }

    private var returnToSelectionTitle: String {
        sourceQueue.count > 1 ? "Return to Current Batch" : "Return to Current Video"
    }

    @ViewBuilder
    private var reviewStep: some View {
        if let selectedSource {
            VStack(spacing: 14) {
                if sourceQueue.count > 1 {
                    sourceQueueView
                }
                selectedSourceHeader(selectedSource)

                if isInspecting {
                    ProgressView("Reading media information…")
                        .padding(.vertical, 24)
                } else if let inspection {
                    HumanReadableAnalysisView(inspection: inspection)

                    DisclosureGroup("Technical details", isExpanded: $technicalDetailsExpanded) {
                        TechnicalInspectionView(inspection: inspection)
                            .padding(.top, 8)
                    }
                    .frame(maxWidth: 760)

                    Text("Inspected read-only with ffprobe")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                HStack {
                    if isBatchReady {
                        Button("Return to Batch Summary", systemImage: "arrow.left") {
                            wizardStep = .convert
                        }
                    } else {
                        Button("Choose Different Videos") {
                            wizardStep = .choose
                        }
                    }
                    Spacer()
                    Button(isBatchReady ? "View Approved Plan" : "Continue to Plan", systemImage: "arrow.right") {
                        wizardStep = .plan
                    }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(inspection == nil || isInspecting)
                }
                .frame(maxWidth: 760)
            }
        }
    }

    @ViewBuilder
    private var planStep: some View {
        if let selectedSource, let inspection {
            VStack(spacing: 14) {
                if sourceQueue.count > 1 {
                    sourceQueueView
                }
                selectedSourceHeader(selectedSource)
                conversionPlan(
                    inspection,
                    sourceURL: selectedSource,
                    showsApprovalAction: !isBatchReady
                )

                HStack {
                    Button("Back to Review", systemImage: "arrow.left") {
                        wizardStep = .review
                    }
                    Spacer()
                    if isBatchReady {
                        Button("Reopen This Plan", systemImage: "pencil") {
                            approvedPlans.removeValue(forKey: currentQueueIndex)
                            isBatchReady = false
                        }
                        Button("Return to Batch Summary", systemImage: "checkmark.seal") {
                            wizardStep = .convert
                        }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                    }
                }
                .frame(maxWidth: 760)
            }
        }
    }

    @ViewBuilder
    private var convertStep: some View {
        if let selectedSource, let inspection {
            let restorationPlan = eligibleRestorationPlan(for: inspection)
            let blockingReason = restorationEnabled
                ? restorationConversionBlockingReason(inspection: inspection)
                : conversionBlockingReason(inspection: inspection)

            VStack(spacing: 14) {
                if sourceQueue.count > 1 {
                    sourceQueueView
                }
                selectedSourceHeader(selectedSource)

                if isBatchReady {
                    batchReadyView
                }

                if restorationBatchController.hasStarted || isBatchReady && batchContainsRestoration {
                    RestorationBatchControlsView(
                        controller: restorationBatchController,
                        sources: sourceQueue,
                        canStart: restorationBatchBlockingReason == nil,
                        disabledReason: restorationBatchBlockingReason,
                        start: beginApprovedBatch
                    )
                } else if restorationEnabled, restorationPlan != nil {
                    FullVideoRestorationControlsView(
                        controller: restorationController,
                        canStart: blockingReason == nil,
                        disabledReason: blockingReason,
                        existingPartialOutput: existingPartialOutput,
                        supportsSavedProgress: sourceQueue.count == 1,
                        keepProgress: $keepRestorationProgress,
                        savedJobDirectory: savedRestorationDirectory,
                        start: { performPrimaryAction(sourceURL: selectedSource, inspection: inspection) }
                    )
                } else {
                    VideoConversionControlsView(
                        controller: conversionController,
                        canStart: blockingReason == nil
                            && (!isBatchReady || batchHasSufficientSpace && duplicateBatchOutputURLs.isEmpty),
                        disabledReason: blockingReason,
                        startButtonTitle: startButtonTitle,
                        batchItemNumber: isBatchRunning ? currentQueueIndex + 1 : nil,
                        batchItemCount: sourceQueue.count,
                        completedBatchCount: completedQueueIndexes.count,
                        existingPartialOutput: existingPartialOutput,
                        start: { performPrimaryAction(sourceURL: selectedSource, inspection: inspection) }
                    )
                }

                if !conversionController.isActive && !restorationController.isActive
                    && !isBatchRunning && !isBatchReady {
                    Button("Choose More Videos…", systemImage: "folder") {
                        isChoosingSource = true
                    }
                    .keyboardShortcut(.defaultAction)
                }
            }
        }
    }

    private var sourceQueueView: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 6) {
                if sourceQueue.count > 5 {
                    ScrollViewReader { queueProxy in
                        ScrollView {
                            sourceQueueRows
                        }
                        .onChange(of: currentQueueIndex) { _, index in
                            queueProxy.scrollTo(index, anchor: .center)
                        }
                        .onAppear {
                            queueProxy.scrollTo(currentQueueIndex, anchor: .center)
                        }
                    }
                    .frame(height: 142)
                } else {
                    sourceQueueRows
                }

                if wizardStep == .convert {
                    Divider()
                    Toggle(
                        "Notify when this batch finishes or stops",
                        isOn: Binding(
                            get: { batchNotificationsEnabled },
                            set: setBatchNotificationsEnabled
                        )
                    )
                    .disabled(isBatchRunning)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } label: {
            Label(queueHeading, systemImage: "list.number")
                .font(.headline)
        }
        .frame(maxWidth: 760)
    }

    private var sourceQueueRows: some View {
        LazyVStack(alignment: .leading, spacing: 6) {
            ForEach(Array(sourceQueue.enumerated()), id: \.offset) { index, source in
                HStack(spacing: 8) {
                    if approvedPlans[index] != nil
                        && !isBatchRunning
                        && completedQueueIndexes.isEmpty
                        && !restorationBatchController.hasStarted {
                        Button {
                            selectApprovedPlan(at: index)
                        } label: {
                            queueRow(index: index, source: source)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(
                            "Review \(source.lastPathComponent), \(queueStatus(for: index))"
                        )
                        .accessibilityHint("Shows this approved conversion plan")
                    } else {
                        queueRow(index: index, source: source)
                    }
                    Button(role: .destructive) {
                        queueIndexPendingRemoval = index
                    } label: {
                        Image(systemName: "minus.circle")
                    }
                    .buttonStyle(.borderless)
                    .help("Remove \(source.lastPathComponent) from this batch")
                    .accessibilityLabel("Remove \(source.lastPathComponent) from batch")
                    .accessibilityHint("Asks for confirmation and does not delete the source file")
                    .disabled(isBatchRunning || conversionController.isActive || restorationBatchController.hasStarted)
                }
                .id(index)
            }
        }
    }

    private var queueHeading: String {
        if isBatchRunning || !completedQueueIndexes.isEmpty || restorationBatchController.hasStarted {
            return "Source queue · \(completedQueueCount) of \(sourceQueue.count) completed"
        }
        return "Source queue · \(approvedPlans.count) of \(sourceQueue.count) approved"
    }

    private func queueRow(index: Int, source: URL) -> some View {
        HStack(spacing: 8) {
            Image(systemName: queueIcon(for: index))
                .foregroundStyle(queueColor(for: index))
                .accessibilityHidden(true)
            Text(source.lastPathComponent)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 8)
            Text(queueStatus(for: index))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .contentShape(Rectangle())
        .font(index == currentQueueIndex ? .body.weight(.semibold) : .body)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(source.lastPathComponent), \(queueStatus(for: index))")
    }

    private func queueIcon(for index: Int) -> String {
        if isCompletedQueueItem(index) { return "checkmark.circle.fill" }
        if isBatchRunning && index == currentQueueIndex { return "play.circle.fill" }
        if approvedPlans[index] != nil { return "checkmark.circle" }
        if index == currentQueueIndex { return "play.circle.fill" }
        return "circle"
    }

    private func queueColor(for index: Int) -> Color {
        if isCompletedQueueItem(index) { return .green }
        if isBatchRunning && index == currentQueueIndex { return .accentColor }
        if approvedPlans[index] != nil { return .blue }
        if index == currentQueueIndex { return .accentColor }
        return .secondary
    }

    private func queueStatus(for index: Int) -> String {
        if restorationBatchController.snapshot.items.indices.contains(index) {
            switch restorationBatchController.snapshot.items[index] {
            case .queued: return "Waiting"
            case .preparing: return "Preparing"
            case .running: return "Restoring"
            case .completed: return "Completed"
            case .failed: return "Failed"
            case .cancelled: return "Cancelled"
            case .notRun: return "Not run"
            }
        }
        if isCompletedQueueItem(index) { return "Completed" }
        if isBatchRunning && index == currentQueueIndex { return "Converting" }
        if !isBatchReady && index == currentQueueIndex { return "Reviewing" }
        if approvedPlans[index] != nil { return "Approved" }
        return "Waiting"
    }

    private var completedQueueCount: Int {
        completedQueueIndexes.count
    }

    private func isCompletedQueueItem(_ index: Int) -> Bool {
        completedQueueIndexes.contains(index)
    }

    private var queueRemovalMessage: String {
        guard let index = queueIndexPendingRemoval, sourceQueue.indices.contains(index) else {
            return "The source file will not be changed or deleted."
        }
        return "\(sourceQueue[index].lastPathComponent) will leave this batch. The source file will not be changed or deleted."
    }

    private func removeQueueItem(at index: Int) {
        guard !isBatchRunning, !conversionController.isActive,
              sourceQueue.count > 1, sourceQueue.indices.contains(index) else { return }

        sourceQueue.remove(at: index)
        approvedPlans = QueueIndexRemapping.remap(approvedPlans, removing: index)
        completedQueueIndexes = QueueIndexRemapping.remap(completedQueueIndexes, removing: index)

        if sourceQueue.count == 1 {
            let remainingPlan = approvedPlans[0]
            approvedPlans = [:]
            isBatchReady = false
            currentQueueIndex = 0
            if let remainingPlan {
                restoreApprovedPlan(remainingPlan)
            } else {
                loadSource(sourceQueue[0])
            }
            return
        }

        currentQueueIndex = QueueIndexRemapping.currentIndex(
            currentQueueIndex,
            removing: index,
            remainingCount: sourceQueue.count
        )

        isBatchReady = approvedPlans.count == sourceQueue.count
        if isBatchReady, let plan = approvedPlans[currentQueueIndex] {
            restoreApprovedPlan(plan)
        } else if selectedSource.map({ !sourceQueue.contains($0) }) ?? true {
            loadSource(sourceQueue[currentQueueIndex])
        }
    }

    private func selectedSourceHeader(_ url: URL) -> some View {
        VStack(spacing: 6) {
            Label(selectedSourceHeading, systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
                .font(.headline)

            Text(url.lastPathComponent)
                .font(.body.weight(.medium))
                .lineLimit(2)
                .multilineTextAlignment(.center)

            Text(url.deletingLastPathComponent().path(percentEncoded: false))
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .frame(maxWidth: 780)
    }

    private var selectedSourceHeading: String {
        guard sourceQueue.count > 1 else { return "Selected video" }
        return "Video \(currentQueueIndex + 1) of \(sourceQueue.count)"
    }

    private func conversionPlan(
        _ inspection: MediaInspection,
        sourceURL: URL,
        showsApprovalAction: Bool
    ) -> some View {
        let restorationPlan = eligibleRestorationPlan(for: inspection)
        let conversionBlockingReason = restorationEnabled
            ? restorationConversionBlockingReason(inspection: inspection)
            : conversionBlockingReason(inspection: inspection)

        return VStack(spacing: 14) {
            ConversionPlanView(
                plan: ConversionPlan(
                    inspection: inspection,
                    gainEnabled: gainEnabled,
                    aacStereoEnabled: aacStereoEnabled,
                    audioMode: removeAudio ? .omit : .convert,
                    outputResolution: outputResolution,
                    forceReencode: forceReencode,
                    colorSelection: colorSelection,
                    subtitleSelection: subtitleSelection,
                    restorationPlan: restorationEnabled ? restorationPlan : nil,
                    outputURL: outputURL,
                    completedOutputURL: conversionController.completedOutputURL,
                    managedPartialOutputURL: conversionController.managedPartialOutputURL
                ),
                sourceURL: sourceURL,
                subtitleStreams: inspection.subtitleStreams,
                sourceDynamicRange: MediaSummary(inspection: inspection).video?.dynamicRange,
                allowsAudioRemoval: !restorationEnabled,
                removeAudio: $removeAudio,
                forceReencode: $forceReencode,
                outputResolution: $outputResolution,
                gainEnabled: $gainEnabled,
                aacStereoEnabled: $aacStereoEnabled,
                colorSelection: Binding(get: { colorSelection }, set: { selection in
                    colorSelection = selection
                    guard let identity = colorConfirmationIdentity else { return }
                    if selection == .confirmUntaggedAsBT709 {
                        SavedColorConfirmation().remember(identity)
                        hasSavedColorConfirmation = true
                    } else {
                        SavedColorConfirmation().forget(identity)
                        hasSavedColorConfirmation = false
                    }
                }),
                subtitleSelection: $subtitleSelection,
                outputURL: $outputURL,
                savedOutputFolderPath: $savedOutputFolderPath,
                saveDefaults: saveCurrentDefaults
            )
            .disabled(isBatchRunning || isBatchReady || isRestorationPreviewActive)

            if colorConfirmationIdentity != nil {
                if hasSavedColorConfirmation {
                    HStack {
                        Text("Using your saved SDR/BT.709 confirmation for this exact file.")
                            .font(.caption).foregroundStyle(.secondary)
                        Button("Forget Saved SDR Confirmation") {
                            if let identity = colorConfirmationIdentity { SavedColorConfirmation().forget(identity) }
                            hasSavedColorConfirmation = false
                            colorSelection = .needsConfirmation
                        }
                    }
                    .disabled(isBatchRunning || isBatchReady || isRestorationPreviewActive)
                } else {
                    Text("Confirming SDR will remember that choice for this exact file. A changed file will require confirmation again.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }

            if let restorationPlan {
                RestorationPlanChoiceView(
                    inspection: inspection,
                    plan: restorationPlan,
                    isEnabled: $restorationEnabled,
                    method: Binding(
                        get: { restorationMethod },
                        set: { method in
                            restorationMethod = method
                            preferredRestorationMethod = method.rawValue
                        }
                    )
                )
                .disabled(isBatchRunning || isBatchReady || isRestorationPreviewActive || removeAudio || outputResolution != .original)

                if outputResolution != .original {
                    Text("Choose Original size to enable AI restoration.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if removeAudio {
                    Text("Turn off Remove all audio to use AI restoration.")
                        .font(.caption).foregroundStyle(.secondary)
                }

                RestorationPreviewView(
                    sourceURL: sourceURL,
                    inspection: inspection,
                    plan: restorationPlan,
                    gainEnabled: gainEnabled,
                    aacStereoEnabled: aacStereoEnabled,
                    disabled: isBatchRunning || isBatchReady || conversionController.isActive,
                    isActive: $isRestorationPreviewActive
                )
            }

            if showsApprovalAction {
                if restorationEnabled && sourceQueue.count == 1 {
                    FullVideoRestorationControlsView(
                        controller: restorationController,
                        canStart: conversionBlockingReason == nil && !isRestorationPreviewActive,
                        disabledReason: isRestorationPreviewActive
                            ? "Cancel or finish the restoration preview before starting conversion."
                            : conversionBlockingReason,
                        existingPartialOutput: existingPartialOutput,
                        supportsSavedProgress: sourceQueue.count == 1,
                        keepProgress: $keepRestorationProgress,
                        savedJobDirectory: savedRestorationDirectory,
                        start: { performPrimaryAction(sourceURL: sourceURL, inspection: inspection) }
                    )
                } else {
                    VideoConversionControlsView(
                        controller: conversionController,
                        canStart: conversionBlockingReason == nil && !isRestorationPreviewActive,
                        disabledReason: isRestorationPreviewActive
                            ? "Cancel or finish the restoration preview before starting conversion."
                            : conversionBlockingReason,
                        startButtonTitle: startButtonTitle,
                        batchItemNumber: nil,
                        batchItemCount: sourceQueue.count,
                        completedBatchCount: completedQueueIndexes.count,
                        existingPartialOutput: existingPartialOutput,
                        start: { performPrimaryAction(sourceURL: sourceURL, inspection: inspection) }
                    )
                }
            }
        }
    }

    private func handleSelection(_ result: Result<[URL], any Error>) {
        switch result {
        case .success(let urls):
            guard !urls.isEmpty else {
                selectionError = "No file was returned by the file picker."
                return
            }

            let supportedSources = urls.filter {
                ["mkv", "mp4", "m4v", "mov"].contains($0.pathExtension.lowercased())
            }
            guard supportedSources.count == urls.count else {
                selectionError = "Every selected source must be an MKV, MP4, M4V, or MOV file."
                return
            }

            guard !restorationBatchController.isActive else { return }
            restorationBatchController.reset()
            sourceQueue = supportedSources
            currentQueueIndex = 0
            approvedPlans = [:]
            completedQueueIndexes = []
            isBatchReady = false
            isBatchRunning = false
            guard let source = sourceQueue.first else { return }
            loadSource(source)
            technicalDetailsExpanded = false
            wizardStep = .review

        case .failure(let error):
            selectionError = error.localizedDescription
        }
    }

    private func chooseSourceFolder() {
        let panel = NSOpenPanel()
        panel.title = "Choose a folder of videos"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let folder = panel.url else { return }
        do {
            let videos = try SourceFolderImport.videos(in: folder)
            guard !videos.isEmpty else {
                selectionError = "This folder contains no supported MKV, MP4, M4V, or MOV video files. Subfolders are not included."
                return
            }
            handleSelection(.success(videos))
        } catch {
            selectionError = "Could not read the selected folder: \(error.localizedDescription)"
        }
    }

    private var startButtonTitle: String {
        guard sourceQueue.count > 1 else { return "Convert Approved Plan" }
        if isBatchReady { return "Start Approved Batch" }
        return currentQueueIndex + 1 < sourceQueue.count
            ? "Approve Plan & Review Next"
            : "Approve Final Plan"
    }

    private var batchReadyView: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 6) {
                Text("All \(sourceQueue.count) conversion plans are approved. No encoding has started yet.")
                if batchContainsRestoration {
                    Text("AI restoration is enabled for \(approvedPlans.values.filter { $0.restorationPlan != nil }.count) of \(sourceQueue.count) videos.")
                        .font(.caption)
                }
                Text("Select any queue row to review it. Start the batch when you are ready, or reopen the selected plan to change it.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Divider()
                if let checks = batchDestinationSpaceChecks {
                    ForEach(checks) { check in
                        Label(
                            "\(check.volumeName): \(DestinationSpaceCheck.format(check.availableBytes)) available; \(DestinationSpaceCheck.format(check.requiredBytes)) required for this batch",
                            systemImage: check.isSufficient ? "externaldrive.fill.badge.checkmark" : "externaldrive.fill.badge.exclamationmark"
                        )
                        .font(.caption)
                        .foregroundStyle(check.isSufficient ? Color.secondary : Color.orange)
                    }
                } else {
                    Label(
                        "Batch destination space could not be verified. Batch start is blocked.",
                        systemImage: "exclamationmark.triangle.fill"
                    )
                    .font(.caption)
                    .foregroundStyle(.orange)
                }
                if duplicateBatchOutputURLs.isEmpty {
                    Label("Every approved output filename is unique.", systemImage: "checkmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(duplicateBatchOutputURLs, id: \.self) { output in
                        Label(
                            "Duplicate batch destination: \(output.path(percentEncoded: false))",
                            systemImage: "exclamationmark.triangle.fill"
                        )
                        .font(.caption)
                        .foregroundStyle(.orange)
                    }
                }
                Button("Reopen Selected Plan", systemImage: "pencil") {
                    approvedPlans.removeValue(forKey: currentQueueIndex)
                    isBatchReady = false
                    wizardStep = .plan
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } label: {
            Label("Batch ready to start", systemImage: "checkmark.seal.fill")
                .font(.headline)
                .foregroundStyle(.green)
        }
        .frame(maxWidth: 760)
    }

    private func loadSource(_ source: URL) {
        conversionController.reset()
        restorationController.reset()
        selectedSource = source
        inspection = nil
        outputResolution = .original
        forceReencode = false
        removeAudio = false
        gainEnabled = defaultGainEnabled
        aacStereoEnabled = defaultAACStereoEnabled
        colorSelection = .needsConfirmation
        colorConfirmationIdentity = nil
        hasSavedColorConfirmation = false
        subtitleSelection = .needsChoice
        outputURL = nil
        restorationEnabled = false
        restorationMethod = preferredModel
        if let savedFolder = validSavedOutputFolder {
            outputURL = OutputNaming.proposedURL(
                sourceURL: source,
                folderURL: savedFolder
            )
        }
        selectionError = nil
        inspect(source)
    }

    private var preferredModel: RestorationMethod {
        RestorationMethod(rawValue: preferredRestorationMethod) ?? .realESRGANX2Plus
    }

    private var validSavedOutputFolder: URL? {
        guard !savedOutputFolderPath.isEmpty else { return nil }
        let folderURL = URL(fileURLWithPath: savedOutputFolderPath, isDirectory: true)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(
            atPath: folderURL.path(percentEncoded: false),
            isDirectory: &isDirectory
        ), isDirectory.boolValue else { return nil }
        return folderURL
    }

    private func inspect(_ source: URL) {
        inspectionTask?.cancel()
        let requestID = UUID()
        inspectionRequestID = requestID
        isInspecting = true

        inspectionTask = Task {
            defer {
                if inspectionRequestID == requestID {
                    inspectionTask = nil
                    isInspecting = false
                }
            }

            do {
                let probe = try MediaProbe()
                let result = try await probe.inspect(source)
                let detectedColor = ColorSelection(video: result.videoStreams.first)
                // Explicit HDR or conflicting evidence always takes precedence over saved assumptions.
                let identity: ColorConfirmationIdentity?
                if detectedColor == .needsConfirmation, result.videoStreams.first?.colorTransfer != "conflicting" {
                    identity = try? await ColorConfirmationIdentity.read(source)
                } else {
                    identity = nil
                }
                guard !Task.isCancelled, inspectionRequestID == requestID, selectedSource == source else { return }
                inspection = result
                removeAudio = result.audioStreams.isEmpty
                colorConfirmationIdentity = identity
                hasSavedColorConfirmation = identity.map { SavedColorConfirmation().isConfirmed($0) } ?? false
                colorSelection = hasSavedColorConfirmation ? .confirmUntaggedAsBT709 : detectedColor
                let recommendedSelection = SubtitleSelection(
                    recommendation: SubtitleRecommendationEngine().recommend(
                        from: result.subtitleStreams,
                        primaryAudio: result.preferredAudioStream
                    )
                )
                subtitleSelection = defaultSubtitleMode == "omit"
                    ? .omit
                    : recommendedSelection
            } catch {
                guard !Task.isCancelled, inspectionRequestID == requestID, selectedSource == source else { return }
                inspection = nil
                selectionError = error.localizedDescription
            }
        }
    }

    private func cancelInspection() {
        inspectionRequestID = UUID()
        inspectionTask?.cancel()
        inspectionTask = nil
        isInspecting = false
    }

    private func saveCurrentDefaults() {
        defaultGainEnabled = gainEnabled
        defaultAACStereoEnabled = aacStereoEnabled
        defaultSubtitleMode = subtitleSelection == .omit ? "omit" : "recommended"
    }

    private func conversionBlockingReason(inspection: MediaInspection) -> String? {
        guard !conversionController.isActive else { return nil }
        do {
            _ = try VideoConversionCommand(
                sourceURL: selectedSource ?? URL(fileURLWithPath: "/"),
                outputURL: outputURL,
                inspection: inspection,
                gainEnabled: gainEnabled,
                aacStereoEnabled: aacStereoEnabled,
                colorSelection: colorSelection,
                subtitleSelection: subtitleSelection,
                audioMode: removeAudio ? .omit : .convert,
                outputResolution: outputResolution,
                forceReencode: forceReencode
            )
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    private func eligibleRestorationPlan(for inspection: MediaInspection) -> RestorationPlan? {
        guard case .eligible(let plan) = RestorationPlanner().plan(for: inspection, method: restorationMethod) else {
            return nil
        }
        return plan
    }

    private func restorationConversionBlockingReason(inspection: MediaInspection) -> String? {
        guard !restorationController.isActive else { return nil }
        guard let plan = eligibleRestorationPlan(for: inspection) else {
            return "This video is not eligible for the reviewed AI restoration plan."
        }
        guard let size = inspection.format.size.flatMap(Int64.init),
              let duration = inspection.format.duration.flatMap(Double.init),
              let requirement = RestorationStorageRequirement.estimate(
                sourceBytes: size,
                durationSeconds: duration,
                frameRate: plan.frameRate,
                exactFrameCount: inspection.videoStreams.first?.numberOfFrames.flatMap(Int64.init),
                plan: plan
              ) else {
            return "AI restoration requires valid source duration and size metadata."
        }
        let restorationVolume = keepRestorationProgress && sourceQueue.count == 1
            ? (savedRestorationDirectory?.deletingLastPathComponent() ?? FileManager.default.temporaryDirectory)
            : FileManager.default.temporaryDirectory
        if let available = try? restorationVolume.resourceValues(
            forKeys: [.volumeAvailableCapacityForImportantUsageKey]
        ).volumeAvailableCapacityForImportantUsage,
           available < requirement.temporaryBytes {
            return "The temporary volume does not have enough free space for this restoration."
        }
        return conversionBlockingReason(inspection: inspection)
    }

    private var existingPartialOutput: URL? {
        guard let outputURL else { return nil }
        let partialURL = VideoConversionCommand.partialOutputURL(for: outputURL)
        return FileManager.default.fileExists(atPath: partialURL.path(percentEncoded: false))
            ? partialURL
            : nil
    }

    private func startVideoConversion(sourceURL: URL, inspection: MediaInspection) {
        do {
            let command = try VideoConversionCommand(
                sourceURL: sourceURL,
                outputURL: outputURL,
                inspection: inspection,
                gainEnabled: gainEnabled,
                aacStereoEnabled: aacStereoEnabled,
                colorSelection: colorSelection,
                subtitleSelection: subtitleSelection,
                audioMode: removeAudio ? .omit : .convert,
                outputResolution: outputResolution,
                forceReencode: forceReencode
            )
            guard let expectedVideo = inspection.videoStreams.first,
                  let duration = (removeAudio ? ConversionAudioMode.omit : .convert).expectedDuration(in: inspection) else {
                throw VideoConversionCommandError.noVideo(file: sourceURL.lastPathComponent)
            }
            try conversionController.start(
                command: command,
                expectedVideo: expectedVideo,
                expectedAudio: inspection.preferredAudioStream,
                videoMode: command.videoMode,
                colorSelection: colorSelection,
                durationSeconds: duration
            )
        } catch {
            selectionError = error.localizedDescription
        }
    }

    private var savedRestorationDirectory: URL? {
        guard let outputURL else { return nil }
        return outputURL.deletingLastPathComponent().appendingPathComponent(
            "SwiftyTranscoder-Restoration-" + outputURL.lastPathComponent, isDirectory: true
        )
    }

    private func startFullVideoRestoration(sourceURL: URL, inspection: MediaInspection) {
        guard let outputURL,
              let plan = eligibleRestorationPlan(for: inspection) else {
            selectionError = "The reviewed AI restoration plan is no longer available."
            return
        }
        restorationController.start(
            sourceURL: sourceURL,
            inspection: inspection,
            outputURL: outputURL,
            plan: plan,
            gainEnabled: gainEnabled,
            aacStereoEnabled: aacStereoEnabled,
            subtitleSelection: subtitleSelection,
            checkpointDirectory: keepRestorationProgress ? savedRestorationDirectory : nil,
            checkpointMode: keepRestorationProgress
                ? (savedRestorationDirectory.map { FileManager.default.fileExists(atPath: $0.path) } == true ? .resume : .create)
                : nil
        )
    }

    private func approveOrStart(sourceURL: URL, inspection: MediaInspection) {
        guard sourceQueue.count > 1 else {
            wizardStep = .convert
            if restorationEnabled {
                startFullVideoRestoration(sourceURL: sourceURL, inspection: inspection)
            } else {
                startVideoConversion(sourceURL: sourceURL, inspection: inspection)
            }
            return
        }

        do {
            _ = try VideoConversionCommand(
                sourceURL: sourceURL,
                outputURL: outputURL,
                inspection: inspection,
                gainEnabled: gainEnabled,
                aacStereoEnabled: aacStereoEnabled,
                colorSelection: colorSelection,
                subtitleSelection: subtitleSelection,
                audioMode: removeAudio ? .omit : .convert,
                outputResolution: outputResolution,
                forceReencode: forceReencode
            )
            guard let outputURL else { return }
            approvedPlans[currentQueueIndex] = ApprovedConversion(
                sourceURL: sourceURL,
                inspection: inspection,
                outputURL: outputURL,
                gainEnabled: gainEnabled,
                aacStereoEnabled: aacStereoEnabled,
                outputResolution: outputResolution,
                forceReencode: forceReencode,
                removeAudio: removeAudio,
                colorSelection: colorSelection,
                subtitleSelection: subtitleSelection,
                restorationPlan: restorationEnabled ? eligibleRestorationPlan(for: inspection) : nil
            )

            if approvedPlans.count == sourceQueue.count {
                isBatchReady = true
                wizardStep = .convert
            } else if let nextIndex = nextUnapprovedIndex {
                currentQueueIndex = nextIndex
                loadSource(sourceQueue[nextIndex])
                technicalDetailsExpanded = false
                wizardStep = .review
            } else {
                selectionError = "A waiting video could not be found in the queue."
            }
        } catch {
            selectionError = error.localizedDescription
        }
    }

    private var nextUnapprovedIndex: Int? {
        let laterIndexes = sourceQueue.indices.filter {
            $0 > currentQueueIndex && approvedPlans[$0] == nil
        }
        return laterIndexes.first ?? sourceQueue.indices.first {
            approvedPlans[$0] == nil
        }
    }

    private func selectApprovedPlan(at index: Int) {
        guard let approved = approvedPlans[index] else { return }
        currentQueueIndex = index
        restoreApprovedPlan(approved)
        technicalDetailsExpanded = false
        wizardStep = .review
    }

    private func restoreApprovedPlan(_ approved: ApprovedConversion) {
        selectedSource = approved.sourceURL
        // This snapshot may belong to a different queue item; never keep another file's identity.
        cancelInspection()
        colorConfirmationIdentity = nil
        hasSavedColorConfirmation = false
        inspection = approved.inspection
        outputURL = approved.outputURL
        gainEnabled = approved.gainEnabled
        aacStereoEnabled = approved.aacStereoEnabled
        removeAudio = approved.removeAudio
        outputResolution = approved.outputResolution
        forceReencode = approved.forceReencode
        colorSelection = approved.colorSelection
        subtitleSelection = approved.subtitleSelection
        restorationEnabled = approved.restorationPlan != nil
        restorationMethod = approved.restorationPlan?.method ?? preferredModel
    }

    private func performPrimaryAction(sourceURL: URL, inspection: MediaInspection) {
        if isBatchReady {
            beginApprovedBatch()
        } else {
            approveOrStart(sourceURL: sourceURL, inspection: inspection)
        }
    }

    private var batchContainsRestoration: Bool {
        approvedPlans.values.contains { $0.restorationPlan != nil }
    }

    private var restorationBatchBlockingReason: String? {
        guard approvedPlans.count == sourceQueue.count else { return "Approve every plan before starting." }
        guard approvedPlans.values.allSatisfy({ $0.restorationPlan != nil }) else {
            return "Enable AI restoration for every video in this batch, or use a separate batch for ordinary conversion."
        }
        guard batchHasSufficientSpace else { return "Destination space is insufficient or could not be checked." }
        guard duplicateBatchOutputURLs.isEmpty else { return "Choose a unique output filename for every video." }
        return nil
    }

    private func beginApprovedBatch() {
        if batchContainsRestoration {
            if let reason = restorationBatchBlockingReason { selectionError = reason; return }
            let jobs = sourceQueue.indices.compactMap { index -> ReviewedRestorationJob? in
                guard let approved = approvedPlans[index], let plan = approved.restorationPlan else { return nil }
                return ReviewedRestorationJob(
                    sourceURL: approved.sourceURL, inspection: approved.inspection, outputURL: approved.outputURL,
                    plan: plan, gainEnabled: approved.gainEnabled, aacStereoEnabled: approved.aacStereoEnabled,
                    subtitleSelection: approved.subtitleSelection
                )
            }
            completedQueueIndexes = []
            isBatchReady = false
            restorationBatchController.start(jobs)
            isBatchRunning = restorationBatchController.isActive
            return
        }
        guard approvedPlans.count == sourceQueue.count else {
            selectionError = "Every queued video must have an approved plan before the batch can start."
            return
        }
        guard batchHasSufficientSpace else {
            selectionError = "The approved batch requires more destination space than is currently available."
            return
        }
        guard duplicateBatchOutputURLs.isEmpty else {
            selectionError = "Two or more approved plans use the same output filename. Reopen a plan and choose a different destination folder."
            return
        }
        completedQueueIndexes = []
        isBatchReady = false
        isBatchRunning = true
        startApprovedConversion(at: 0)
    }

    private var batchHasSufficientSpace: Bool {
        batchDestinationSpaceChecks?.allSatisfy(\.isSufficient) == true
    }

    private var batchDestinationSpaceChecks: [BatchDestinationSpaceCheck]? {
        guard approvedPlans.count == sourceQueue.count else { return nil }
        var checksByVolume: [String: BatchDestinationSpaceCheck] = [:]

        for approved in approvedPlans.values {
            guard let itemCheck = DestinationSpaceCheck.evaluate(
                inspection: approved.inspection,
                outputURL: approved.outputURL
            ) else { return nil }
            let folderURL = approved.outputURL.deletingLastPathComponent()
            guard let values = try? folderURL.resourceValues(
                forKeys: [.volumeIdentifierKey, .volumeNameKey]
            ), let identifier = values.volumeIdentifier else { return nil }
            let key = String(describing: identifier)
            let volumeName = values.volumeName ?? folderURL.path(percentEncoded: false)

            if let existing = checksByVolume[key] {
                let total = existing.requiredBytes.addingReportingOverflow(itemCheck.requiredBytes)
                guard !total.overflow else { return nil }
                checksByVolume[key] = BatchDestinationSpaceCheck(
                    id: key,
                    volumeName: volumeName,
                    availableBytes: min(existing.availableBytes, itemCheck.availableBytes),
                    requiredBytes: total.partialValue
                )
            } else {
                checksByVolume[key] = BatchDestinationSpaceCheck(
                    id: key,
                    volumeName: volumeName,
                    availableBytes: itemCheck.availableBytes,
                    requiredBytes: itemCheck.requiredBytes
                )
            }
        }

        return checksByVolume.values.sorted { $0.volumeName < $1.volumeName }
    }

    private var duplicateBatchOutputURLs: [URL] {
        let grouped = Dictionary(grouping: approvedPlans.values) { approved in
            CanonicalOutputPath.key(for: approved.outputURL)
        }
        return grouped.values.compactMap { matches in
            guard matches.count > 1 else { return nil }
            return matches[0].outputURL
        }
        .sorted { $0.path(percentEncoded: false) < $1.path(percentEncoded: false) }
    }

    private func startApprovedConversion(at index: Int) {
        guard let approved = approvedPlans[index] else {
            isBatchRunning = false
            selectionError = "The approved plan for video \(index + 1) is unavailable."
            sendBatchNotification(
                title: "SwiftyTranscoder Batch Stopped",
                body: "The approved plan for video \(index + 1) was unavailable."
            )
            return
        }
        currentQueueIndex = index
        selectedSource = approved.sourceURL
        // This snapshot may belong to a different queue item; never keep another file's identity.
        cancelInspection()
        colorConfirmationIdentity = nil
        hasSavedColorConfirmation = false
        inspection = approved.inspection
        outputURL = approved.outputURL
        gainEnabled = approved.gainEnabled
        aacStereoEnabled = approved.aacStereoEnabled
        removeAudio = approved.removeAudio
        outputResolution = approved.outputResolution
        forceReencode = approved.forceReencode
        colorSelection = approved.colorSelection
        subtitleSelection = approved.subtitleSelection
        conversionController.reset()
        startVideoConversion(sourceURL: approved.sourceURL, inspection: approved.inspection)
        if !conversionController.isActive {
            isBatchRunning = false
            sendBatchNotification(
                title: "SwiftyTranscoder Batch Stopped",
                body: "Conversion could not start for \(approved.sourceURL.lastPathComponent)."
            )
        }
    }

    private func handleConversionPhaseChange(_ phase: VideoConversionController.Phase) {
        guard isBatchRunning, !restorationBatchController.hasStarted else { return }
        switch phase {
        case .completed:
            completedQueueIndexes.insert(currentQueueIndex)
            let nextIndex = currentQueueIndex + 1
            guard nextIndex < sourceQueue.count else {
                isBatchRunning = false
                sendBatchNotification(
                    title: "SwiftyTranscoder Batch Complete",
                    body: "Successfully converted \(sourceQueue.count) videos."
                )
                return
            }
            Task { @MainActor in
                await Task.yield()
                startApprovedConversion(at: nextIndex)
            }
        case .failed:
            isBatchRunning = false
            sendBatchNotification(
                title: "SwiftyTranscoder Batch Stopped",
                body: "Conversion failed for \(sourceQueue[currentQueueIndex].lastPathComponent)."
            )
        case .cancelled:
            isBatchRunning = false
            sendBatchNotification(
                title: "SwiftyTranscoder Batch Cancelled",
                body: "Stopped at \(sourceQueue[currentQueueIndex].lastPathComponent)."
            )
        default:
            break
        }
    }

    private func handleRestorationBatchChange(_ snapshot: RestorationBatchSnapshot) {
        completedQueueIndexes = Set(snapshot.items.indices.filter {
            if case .completed = snapshot.items[$0] { return true }
            return false
        })
        if let index = snapshot.activeIndex, let approved = approvedPlans[index] {
            currentQueueIndex = index
            restoreApprovedPlan(approved)
        }
        isBatchRunning = restorationBatchController.isActive
        switch snapshot.phase {
        case .finished:
            sendBatchNotification(title: "SwiftyTranscoder Restoration Batch Finished",
                                  body: "Completed \(completedQueueIndexes.count) of \(sourceQueue.count) videos. Review the per-file results.")
        case .cancelled:
            sendBatchNotification(title: "SwiftyTranscoder Restoration Batch Cancelled",
                                  body: "Completed \(completedQueueIndexes.count) videos; remaining jobs were stopped.")
        case .rejected(let message):
            sendBatchNotification(title: "SwiftyTranscoder Restoration Batch Stopped", body: message)
        default: break
        }
    }

    private func setBatchNotificationsEnabled(_ enabled: Bool) {
        guard enabled else {
            batchNotificationsEnabled = false
            return
        }
        Task { @MainActor in
            do {
                let granted = try await BatchNotificationService.requestAuthorization()
                batchNotificationsEnabled = granted
                if !granted {
                    notificationError = "Notifications were not allowed. You can change this in System Settings."
                }
            } catch {
                batchNotificationsEnabled = false
                notificationError = error.localizedDescription
            }
        }
    }

    private func sendBatchNotification(title: String, body: String) {
        guard batchNotificationsEnabled else { return }
        Task { @MainActor in
            do {
                try await BatchNotificationService.send(title: title, body: body)
            } catch {
                notificationError = error.localizedDescription
            }
        }
    }
}

private struct ApprovedConversion {
    let sourceURL: URL
    let inspection: MediaInspection
    let outputURL: URL
    let gainEnabled: Bool
    let aacStereoEnabled: Bool
    let outputResolution: OutputResolution
    let forceReencode: Bool
    let removeAudio: Bool
    let colorSelection: ColorSelection
    let subtitleSelection: SubtitleSelection
    let restorationPlan: RestorationPlan?
}

private struct BatchDestinationSpaceCheck: Identifiable {
    let id: String
    let volumeName: String
    let availableBytes: Int64
    let requiredBytes: Int64

    var isSufficient: Bool { availableBytes >= requiredBytes }
}
