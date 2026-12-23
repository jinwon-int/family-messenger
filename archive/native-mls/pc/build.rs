//! 윈도우 실행 파일의 매니페스트: 새 모양의 단추와 목록(공용 컨트롤 6판)을 쓴다. 관리자 권한은 요구하지 않는다(링커의 기본값).

fn main() {
    println!("cargo:rerun-if-changed=build.rs");
    if std::env::var("CARGO_CFG_TARGET_ENV").as_deref() == Ok("msvc") {
        println!("cargo:rustc-link-arg-bin=hande-pc=/MANIFEST:EMBED");
        println!(
            "cargo:rustc-link-arg-bin=hande-pc=/MANIFESTDEPENDENCY:type='win32' name='Microsoft.Windows.Common-Controls' version='6.0.0.0' \
             processorArchitecture='*' publicKeyToken='6595b64144ccf1df' language='*'"
        );
    }
}
