//! 윈도우 실행 파일의 매니페스트(`hande-pc.manifest`): 새 모양의 단추와 목록(공용 컨트롤 6판), 화면의 실제 픽셀, 그리고 알림·시작 메뉴까지
//! 빠짐없는 창 목록. 관리자 권한은 요구하지 않는다(링커의 기본값). 화면을 찍는 시험 프로그램에도 같은 것을 넣는다.

fn main() {
    println!("cargo:rerun-if-changed=build.rs");
    println!("cargo:rerun-if-changed=hande-pc.manifest");
    if std::env::var("CARGO_CFG_TARGET_ENV").as_deref() == Ok("msvc") {
        let manifest = std::path::Path::new(&std::env::var("CARGO_MANIFEST_DIR").expect("cargo sets it")).join("hande-pc.manifest");
        for target in ["bin=hande-pc", "tests"] {
            println!("cargo:rustc-link-arg-{target}=/MANIFEST:EMBED");
            println!("cargo:rustc-link-arg-{target}=/MANIFESTINPUT:{}", manifest.display());
        }
    }
}
