import SwiftUI

/// Settings → Dock 미리보기, while it is on.
struct DockSettingsView: View {
    @StateObject private var setup = PermissionSetup(fresh: false)
    @AppStorage(DockPreview.heightKey) private var height = DockPreview.defaultHeight
    @AppStorage(DockPreview.delayKey) private var delay = DockPreview.defaultDelay

    var body: some View {
        Form {
            Section {
                ChoiceRow("크기", selection: $height,
                          options: [("작게", 90, "창이 많아도 한 줄에 더 많이 보여요."),
                                    ("보통", 120, "창 모습을 알아보기 좋은 크기예요."),
                                    ("크게", 165, "창 안의 내용까지 알아보기 쉬워요.")])
                ChoiceRow("뜨는 속도", selection: $delay,
                          options: [("빠르게", 120, "아이콘에 마우스를 올리면 거의 바로 떠요."),
                                    ("보통", 350, "아이콘에 잠깐 머무르면 떠요."),
                                    ("천천히", 700, "아이콘에 조금 오래 머물러야 떠요.")])
            } footer: {
                SettingsNote("다른 데스크탑에 있거나 전체 화면인 창도 보여요. 누르면 그 데스크탑으로 넘어가요. 재생 중인 영상은 안 보이는 동안에도 계속 그려서 배터리를 조금 더 써요.")
            }
            WindowPermissions(setup: setup)
        }
        .task { await setup.follow() }
        .onDisappear { setup.cancel() }
    }
}

/// What the Dock preview and ⌘Tab need.
struct WindowPermissions: View {
    @ObservedObject var setup: PermissionSetup

    var body: some View {
        Section {
            PermissionStateRow(item: .mediaKeys, setup: setup)
            PermissionStateRow(item: .screen, setup: setup)
        } header: {
            Text("필요한 권한")
        } footer: {
            SettingsNote("창 모습은 보여주는 동안과 전체 화면이나 다른 데스크탑으로 옮겨 갈 때 찍어요. 메모리에만 두고, 저장하거나 밖으로 보내지 않아요. 허용했는데도 창 모습이 안 보이면 Dallang을 다시 실행해 주세요.")
        }
    }
}
