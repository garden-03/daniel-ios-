import SwiftUI

struct SettingsView: View {
    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()

                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        HStack(spacing: 12) {
                            Image("Avatar")
                                .resizable()
                                .scaledToFill()
                                .frame(width: 64, height: 64)
                                .clipShape(Circle())

                            VStack(alignment: .leading, spacing: 4) {
                                Text("Daniel")
                                    .font(.title3.bold())
                                    .foregroundColor(.white)
                                Text("SMC 모의 자동매매 · 가상 머니 전용")
                                    .font(.caption)
                                    .foregroundColor(.gray)
                            }
                        }

                        infoBlock(
                            title: "이 앱은",
                            body: "만든 트레이딩 데스크를 그대로 앱 형식으로 옮긴 Daniel 전용 앱이야. 차트·포지션·신호·분석·뉴스·설정으로 나뉘어 있어."
                        )

                        infoBlock(
                            title: "매매 엔진",
                            body: "자동매매 평가는 서버에서 매분 돌아가. 앱을 닫아도 멈추지 않아. 이 앱은 화면을 보여주는 창구야."
                        )

                        infoBlock(
                            title: "시세 출처",
                            body: "시세 탭은 OKX 공개 API를 써. 바이비트 지역 차단 때문에 데스크 본체도 OKX 데이터를 대체로 사용 중이야."
                        )

                        infoBlock(
                            title: "주의",
                            body: "실제 돈으로 주문하는 기능은 없어. 가상 머니 테스트 전용이야. 애플 아이디 비밀번호는 AltStore 공식 도구에서만 입력하고, 다른 곳에는 절대 입력하지 마."
                        )

                        Text("버전 1.0")
                            .font(.caption2)
                            .foregroundColor(.gray)
                    }
                    .padding(20)
                }
            }
            .navigationTitle("설정")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private func infoBlock(title: String, body: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.headline)
                .foregroundColor(.white)
            Text(body)
                .font(.subheadline)
                .foregroundColor(.gray)
        }
    }
}
