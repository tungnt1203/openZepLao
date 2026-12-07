import OpenZelKit
import SwiftUI

/// Chuyển lịch sử giữa hai máy. `offer == nil` là máy mới đang xin, ngược lại là máy cũ được hỏi.
struct TransferSheet: View {
    private enum Phase { case asking, waiting, comparing, moving, done, failed }

    let model: AppModel
    var offer: HistoryOffer?
    @Environment(\.dismiss) private var dismiss
    @State private var phase = Phase.waiting
    @State private var code: String?
    @State private var problem: String?
    /// Id yêu cầu đang mở, để huỷ khi đóng giữa chừng.
    @State private var transferId: String?
    @State private var work: Task<Void, Never>?
    @State private var confirmedCode = false

    private var receiving: Bool { offer == nil }

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: phase == .done ? "checkmark.circle.fill" : "laptopcomputer.and.arrow.down")
                .font(.system(size: 40))
                .foregroundStyle(phase == .done ? .green : Theme.accent)
            Text(receiving ? "Lấy tin nhắn từ máy khác" : "Chuyển tin nhắn sang máy khác").font(.title3.bold())
            Text(message).multilineTextAlignment(.center).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if phase == .comparing, let code {
                Text(code).font(.system(size: 34, weight: .semibold, design: .monospaced)).kerning(4)
            }
            if phase == .waiting || phase == .moving { ProgressView().controlSize(.small) }
            HStack {
                if phase == .done || phase == .failed {
                    Button("Đóng") { dismiss() }.keyboardShortcut(.defaultAction)
                } else {
                    Button(phase == .asking ? "Từ chối" : "Huỷ", role: .cancel) { cancel() }
                        .keyboardShortcut(.cancelAction)
                }
                if phase == .asking {
                    Button("Tiếp tục") { start() }.buttonStyle(.borderedProminent)
                }
                if phase == .comparing {
                    Button("Hai mã giống nhau") { confirmedCode = true }.buttonStyle(.borderedProminent)
                }
            }
        }
        .padding(24)
        .frame(width: 400)
        .background(Theme.panel)
        .interactiveDismissDisabled()
        .onAppear {
            if let offer {
                transferId = offer.id
                phase = .asking
            } else {
                start()
            }
        }
        .onDisappear { work?.cancel() }
    }

    private var message: String {
        switch phase {
        case .asking:
            "“\(offer?.deviceName ?? "")” vừa xin lịch sử chat của bạn. Chỉ tiếp tục nếu đó là máy của bạn."
        case .waiting:
            receiving ? "Mở openZel trên máy cũ và đồng ý yêu cầu." : "Đang chờ máy mới…"
        case .comparing:
            "So mã này với mã trên máy kia. Khác nhau thì bấm Huỷ."
        case .moving:
            receiving ? "Đang chờ máy cũ gửi. Nhớ xác nhận mã trên máy cũ." : "Đang gửi…"
        case .done:
            receiving ? "Đã nhận xong lịch sử chat." : "Đã gửi. Máy mới sẽ nhận trong giây lát."
        case .failed:
            problem ?? "Không chuyển được"
        }
    }

    private func start() {
        phase = .waiting
        work = Task {
            do {
                guard let session = model.session else { return }
                if let offer {
                    let sender = try await session.accept(offer)
                    try await compare { try await session.code(for: sender) }
                    try await session.sendHistory(sender)
                } else {
                    let receiver = try await session.requestHistory()
                    transferId = receiver.id
                    try await compare { try await session.code(for: receiver) }
                    while try await !session.receiveHistory(receiver) { try await Task.sleep(for: .seconds(1)) }
                }
                phase = .done
            } catch is CancellationError {
            } catch {
                problem = AppModel.describe(error)
                phase = .failed
            }
        }
    }

    /// Hiện mã rồi chờ người dùng xác nhận. Vẫn hỏi server để biết máy kia có huỷ không.
    private func compare(_ next: () async throws -> String?) async throws {
        while !confirmedCode {
            if let shown = try await next() {
                code = shown
                phase = .comparing
            }
            try await Task.sleep(for: .seconds(1))
        }
        phase = .moving
    }

    private func cancel() {
        work?.cancel()
        if let id = transferId, let session = model.session {
            // Yêu cầu có thể đã hết hạn hoặc máy kia huỷ trước: không cần báo lỗi.
            Task { try? await session.cancelTransfer(id) }
        }
        dismiss()
    }
}
