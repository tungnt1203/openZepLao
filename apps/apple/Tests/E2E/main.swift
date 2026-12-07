// Kiểm thử đầu cuối: client Swift thật qua server thật.
// Cần server chạy sẵn. Không dùng Keychain, dữ liệu ghi vào thư mục tạm.
// Mỗi flow nằm trong Flows/, phần dùng chung trong Support/. Thứ tự dưới đây là bắt buộc.
import Foundation

let world = try await World()
try await messagingFlow(world)
let newB = try await multiDeviceFlow(world)
try await fileFlow(world, newB: newB)
try await deviceRemovalFlow(world, newB: newB)
try await localFlows()
try historyFlow()
let moved = try await transferFlow()
try await linkFlow()
try await syncFlow()
try await queueFlow(moved)
try await messageActionFlow(world)
let (group, fromA) = try await groupFlow(world)
try await groupMessageFlow(world, group: group)
let stranger = try await groupAdminFlow(world, group: group)
try await cloudFlow(world)
try await groupExtrasFlow(world, group: group, fromA: fromA, stranger: stranger)
try await profileFlow(world, group: group)
try await postFlow(world)
try await blockFlow(world)
try await accountFlow(world)
try FileManager.default.removeItem(at: root)
print("XONG")
exit(0)
