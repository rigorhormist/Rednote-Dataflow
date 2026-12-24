#if DEBUG
import AppKit
import ScreenCaptureKit

/// The review bundle can capture its own window. Never record the display,
/// system audio, cursor, other processes or a user's live account.
final class ReviewRecording:NSObject,SCRecordingOutputDelegate {
    private var stream:SCStream?
    private let lock=NSLock()
    private var finished=false
    private var failure:Error?

    @MainActor func start(window:NSWindow,url:URL) async throws {
        let content=try await SCShareableContent.currentProcess
        guard Bundle.main.bundleIdentifier=="studio.dataflow.review",
              let target=content.windows.first(where:{ $0.windowID==window.windowNumber }) else {
            throw FlowError("找不到预览窗口。")
        }
        let config=SCStreamConfiguration()
        config.width=Int(window.frame.width)
        config.height=Int(window.frame.height)
        config.minimumFrameInterval=CMTime(value:1,timescale:30)
        config.showsCursor=false
        config.capturesAudio=false
        config.captureMicrophone=false
        config.ignoreShadowsSingleWindow=true
        config.ignoreGlobalClipSingleWindow=true
        let stream=SCStream(filter:SCContentFilter(desktopIndependentWindow:target),configuration:config,delegate:nil)
        let output=SCRecordingOutputConfiguration()
        output.outputURL=url
        output.outputFileType = .mp4
        output.videoCodecType = .h264
        try stream.addRecordingOutput(SCRecordingOutput(configuration:output,delegate:self))
        self.stream=stream
        try await stream.startCapture()
    }

    func recordingOutputDidFinishRecording(_ recordingOutput:SCRecordingOutput) {
        lock.withLock { finished=true }
    }
    func recordingOutput(_ recordingOutput:SCRecordingOutput,didFailWithError error:Error) {
        lock.withLock { finished=true;failure=error }
    }
    @MainActor func stop() async throws {
        try await stream?.stopCapture()
        let limit=ContinuousClock.now.advanced(by:.seconds(8))
        while !lock.withLock({ finished }) && ContinuousClock.now<limit {
            try await Task.sleep(for:.milliseconds(75))
        }
        if let error=lock.withLock({ failure }) { throw error }
        if !lock.withLock({ finished }) { throw FlowError("预览录制超时") }
        stream=nil
    }
}
#endif
