{
  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.05";
    kido = {
      url = "github:kido-sh/kido";
      flake = false;
    };
  };

  outputs = { self, nixpkgs, kido }:
    let
      system = "aarch64-linux";
      basePkgs = import nixpkgs { inherit system; };
      toolchain = import ./nix/toolchain { inherit basePkgs; };
      darwin = import ./nix/darwin { inherit toolchain; };
      kl = import ./nix/kl { inherit toolchain darwin; };
      image = import ./nix/image {
        inherit toolchain darwin kl kido;
        revision = self.rev or self.dirtyRev or "unknown";
        nixpkgsRev = nixpkgs.rev;
        lastModifiedDate = self.lastModifiedDate or "19800101000000";
      };
    in
    {
      checks.${system} = {
        virtiofs-fuzz = basePkgs.callPackage ./nix/checks/virtiofs-fuzz.nix { };
        virtiofs-unit = basePkgs.callPackage ./nix/checks/virtiofs-unit.nix { };
        virtiofs-analyze = darwin.virtiofsAnalyzeBuild;
        sbom = image.sbom;
      };

      packages.${system} = {
        default = image.image;
        inherit (image) image oci disk rootfs kc loader agent kl sbom;
        swift-rootfs = image.swiftRootfs;
        swift-disk = image.swiftDisk;
        swift-image = image.swiftImage;
        swift-oci = image.swiftOci;
        desktop-rootfs = image.desktopRootfs;
        desktop-disk = image.desktopDisk;
        desktop-image = image.desktopImage;
        desktop-oci = image.desktopOci;
        kernel = darwin.kernelArm64VirtBuild;
        kexts = darwin.kextsArm64Build;
        libsystem = darwin.libSystemArm64Build;
        compat-stubs = darwin.compatStubsArm64eBuild;
        metal = darwin.metalArm64Build;
        quartzcore = darwin.quartzCoreArm64Build;
        uniformtypeidentifiers = darwin.uniformTypeIdentifiersArm64Build;
        libcompression = darwin.libcompressionArm64Build;
        security = darwin.securityArm64Build;
        foundation = darwin.foundationArm64Build;
        iosurface = darwin.ioSurfaceArm64Build;
        suisei = darwin.suiseiArm64Build;
        yozora = darwin.yozoraArm64Build;
        minato = darwin.minatoArm64Build;
        mio = darwin.mioArm64Build;
        harfbuzz = darwin.harfbuzzArm64Build;
        desktop-fonts = darwin.desktopFontsBuild;
        skylight = darwin.skyLightArm64Build;
        coregraphics = darwin.coreGraphicsArm64Build;
        coretext = darwin.coreTextArm64Build;
        appkit = darwin.appKitArm64Build;
        gamecontroller = darwin.gameControllerArm64Build;
        servicemanagement = darwin.serviceManagementArm64Build;
        uikit = darwin.uiKitArm64Build;
        combine = kl.arm64.combine;
        libswiftUIKit = kl.arm64.libswiftUIKit;
        libswiftAppKit = kl.arm64.libswiftAppKit;
        swiftui = kl.arm64.swiftui;
        arm64e-tests = darwin.arm64eTestsBuild;
        curl = darwin.curlArm64Build;
        libressl = darwin.libresslArm64eBuild;
        sw_vers = darwin.swVersArm64Build;
        metal-info = darwin.metalInfoArm64Build;
        knpu-info = darwin.knpuInfoArm64Build;
        expat = darwin.expatArm64eBuild;
        libiconv = darwin.iconvArm64eBuild;
        libutil = darwin.libutilArm64eBuild;
        xcselect = darwin.xcselectArm64eBuild;
        nghttp2 = darwin.nghttp2Arm64eBuild;
        sqlite = darwin.sqliteDylibArm64eBuild;
        kl-libffi = kl.arm64.libffi;
        kl-libxml2 = kl.arm64.libxml2;
        kl-libxslt = kl.arm64.libxslt;
        kl-libarchive = kl.arm64.libarchive;
        kl-libpcre2 = kl.arm64.libpcre2;
        kl-libpcre = kl.arm64.libpcre;
        kl-libpcap = kl.arm64.libpcap;
        kl-libxar = kl.arm64.libxar;
        kl-libpam = kl.arm64.libpam;
        kl-python3 = kl.arm64.python3;
        kl-swift-runtime = kl.arm64.swiftRuntime;
        kl-combine = kl.arm64.combine;
        kl-swift-overlays = kl.arm64.swiftOverlays;
        kl-swift-crypto-network = kl.arm64.swiftCryptoNetwork;
        kl-accelerate = kl.arm64.accelerate;
        kl-darwin-sdk = kl.arm64.darwinSdk;
        kl-jq = kl.arm64.jq;
        kl-openssh = kl.arm64.openssh;
        kl-bash = kl.arm64.bash;
        kl-git = kl.arm64.git;
        kl-standard = kl.arm64.standard;
        kl-all = kl.arm64.all;
        kl-cli-copyleft = kl.arm64.cliCopyleft;
        kl-all-with-cli = kl.arm64.allWithCli;
        kl-arm64e-libffi = kl.arm64e.libffi;
        kl-arm64e-libxml2 = kl.arm64e.libxml2;
        kl-arm64e-libxslt = kl.arm64e.libxslt;
        kl-arm64e-libarchive = kl.arm64e.libarchive;
        kl-arm64e-libpcre2 = kl.arm64e.libpcre2;
        kl-arm64e-libpcre = kl.arm64e.libpcre;
        kl-arm64e-libpcap = kl.arm64e.libpcap;
        kl-arm64e-libxar = kl.arm64e.libxar;
        kl-arm64e-libpam = kl.arm64e.libpam;
        kl-arm64e-python3 = kl.arm64e.python3;
        kl-arm64e-swift-runtime = kl.arm64e.swiftRuntime;
        kl-arm64e-combine = kl.arm64e.combine;
        kl-arm64e-swift-overlays = kl.arm64e.swiftOverlays;
        kl-arm64e-swift-crypto-network = kl.arm64e.swiftCryptoNetwork;
        kl-arm64e-accelerate = kl.arm64e.accelerate;
        kl-arm64e-darwin-sdk = kl.arm64e.darwinSdk;
        kl-arm64e-jq = kl.arm64e.jq;
        kl-arm64e-openssh = kl.arm64e.openssh;
        kl-arm64e-bash = kl.arm64e.bash;
        kl-arm64e-standard = kl.arm64e.standard;
        kl-arm64e-all = kl.arm64e.all;
        kl-arm64e-cli-copyleft = kl.arm64e.cliCopyleft;
        kl-arm64e-all-with-cli = kl.arm64e.allWithCli;
      };
    };
}
