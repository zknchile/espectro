use std::{
    env,
    path::{Path, PathBuf},
    process::Command,
};

fn compile(source: &str, output: &Path) {
    let status = Command::new("xcrun")
        .args([
            "clang",
            "-fobjc-arc",
            "-std=gnu11",
            "-O2",
            "-Wall",
            "-Wextra",
            "-mmacosx-version-min=14.2",
            "-c",
            source,
            "-o",
        ])
        .arg(output)
        .status()
        .expect("Could not run clang");
    assert!(status.success(), "Could not compile {source}");
    println!("cargo:rerun-if-changed={source}");
}

fn main() {
    let out = PathBuf::from(env::var_os("OUT_DIR").unwrap());
    let mut sources = vec!["native/audio.m"];
    let mut frameworks = vec!["CoreAudio", "Foundation"];
    if env::var_os("CARGO_FEATURE_VISUAL").is_some() {
        sources.extend([
            "native/metal_surface.m",
            "native/brain_renderer.m",
            "native/forest_renderer.m",
        ]);
        println!("cargo:rerun-if-changed=native/brain_renderer.h");
        println!("cargo:rerun-if-changed=native/forest_renderer.h");
        frameworks.extend(["AppKit", "CoreGraphics", "CoreVideo", "ImageIO", "Metal"]);
    }

    let mut objects = Vec::new();
    for source in sources {
        let object = out
            .join(Path::new(source).file_stem().unwrap())
            .with_extension("o");
        compile(source, &object);
        objects.push(object);
    }
    let archive = Command::new("xcrun")
        .args(["ar", "rcs"])
        .arg(out.join("libespectro_native.a"))
        .args(objects)
        .status()
        .expect("Could not run ar");
    assert!(archive.success(), "Could not archive the native code");
    println!("cargo:rustc-link-search=native={}", out.display());
    println!("cargo:rustc-link-lib=static=espectro_native");
    for framework in frameworks {
        println!("cargo:rustc-link-lib=framework={framework}");
    }
}
