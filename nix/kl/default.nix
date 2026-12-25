# SPDX-License-Identifier: Apache-2.0
# Copyright (c) 2026 The kido authors
#
# Modular kl system package recipes for KidoDarwin, parameterized by target
# architecture (arm64 = strictly portable ARMv8.0-A, arm64e = Apple Silicon PAC).
{ toolchain, darwin }:

let
  inherit (toolchain)
    pkgs
    appleSdk
    nativeLd
    darwinCrossToolchain
    ;
  lib = pkgs.lib;
  swiftSources = pkgs.callPackage (pkgs.path + "/pkgs/development/compilers/swift/sources.nix") { };

  mkSet = arch:
    let
      libffi = pkgs.callPackage ./libffi.nix {
        inherit darwinCrossToolchain nativeLd appleSdk arch;
        libSystem = darwin.libSystemArm64Build;
        inherit (pkgs) libffiReal;
      };
      libxml2 = pkgs.callPackage ./libxml2.nix {
        inherit darwinCrossToolchain nativeLd appleSdk arch;
        libSystem = darwin.libSystemArm64Build;
        libz = darwin.libzDylibArm64Build;
        zlibDev = pkgs.zlib.dev;
        libiconv = darwin.iconvArm64eBuild;
        inherit (pkgs) libxml2;
      };
      libxslt = pkgs.callPackage ./libxslt.nix {
        inherit darwinCrossToolchain nativeLd appleSdk arch;
        libSystem = darwin.libSystemArm64Build;
        libz = darwin.libzDylibArm64Build;
        libiconv = darwin.iconvArm64eBuild;
        klLibxml2 = libxml2;
        inherit (pkgs) libxslt;
      };
      libarchive = pkgs.callPackage ./libarchive.nix {
        inherit darwinCrossToolchain nativeLd appleSdk arch;
        libSystem = darwin.libSystemArm64Build;
        libz = darwin.libzDylibArm64Build;
        zlibDev = pkgs.zlib.dev;
        libbz2 = darwin.libbz2DylibArm64eBuild;
        bzip2Dev = pkgs.bzip2.dev;
        liblzma = darwin.liblzmaDylibArm64eBuild;
        xzDev = pkgs.xz.dev;
        libiconv = darwin.iconvArm64eBuild;
        expat = darwin.expatArm64eBuild;
        libressl = darwin.libresslArm64eBuild;
        inherit (pkgs) libarchive;
      };
      libpcre2 = pkgs.callPackage ./libpcre2.nix {
        inherit darwinCrossToolchain nativeLd appleSdk arch;
        libSystem = darwin.libSystemArm64Build;
        inherit (pkgs) pcre2;
      };
      libpcre = pkgs.callPackage ./libpcre.nix {
        inherit darwinCrossToolchain nativeLd appleSdk arch;
        libSystem = darwin.libSystemArm64Build;
        inherit (pkgs) pcre;
      };
      libpcap = pkgs.callPackage ./libpcap.nix {
        inherit darwinCrossToolchain nativeLd appleSdk arch;
        libSystem = darwin.libSystemArm64Build;
        inherit (pkgs) libpcap;
      };
      libxar = pkgs.callPackage ./libxar.nix {
        inherit darwinCrossToolchain nativeLd appleSdk arch;
        libSystem = darwin.libSystemArm64Build;
        libz = darwin.libzDylibArm64Build;
        zlibDev = pkgs.zlib.dev;
        libbz2 = darwin.libbz2DylibArm64eBuild;
        bzip2Dev = pkgs.bzip2.dev;
        liblzma = darwin.liblzmaDylibArm64eBuild;
        xzDev = pkgs.xz.dev;
        libiconv = darwin.iconvArm64eBuild;
        libressl = darwin.libresslArm64eBuild;
        klLibxml2 = libxml2;
        inherit (pkgs) xar;
      };
      libpam = pkgs.callPackage ./libpam.nix {
        inherit darwinCrossToolchain nativeLd appleSdk arch;
        libSystem = darwin.libSystemArm64Build;
        inherit (pkgs) openpam;
      };
      python3 = pkgs.callPackage ./python3.nix {
        inherit darwinCrossToolchain nativeLd appleSdk arch;
        libSystem = darwin.libSystemArm64Build;
        libz = darwin.libzDylibArm64Build;
        zlibDev = pkgs.zlib.dev;
        libbz2 = darwin.libbz2DylibArm64eBuild;
        bzip2Dev = pkgs.bzip2.dev;
        liblzma = darwin.liblzmaDylibArm64eBuild;
        xzDev = pkgs.xz.dev;
        sqlite = darwin.sqliteDylibArm64eBuild;
        klLibffi = libffi;
        inherit (pkgs) python3;
      };
      swiftRuntime = pkgs.callPackage ./swift-runtime.nix {
        inherit darwinCrossToolchain nativeLd appleSdk arch;
        inherit (pkgs) llvmPackages_21 swiftPackages;
        swiftSrc = swiftSources.swift;
        swiftStringProcessingSrc = swiftSources.swift-experimental-string-processing;
        swiftVersion = swiftSources.version;
        libSystem = darwin.libSystemArm64Build;
        libobjc = darwin.libobjcArm64Build;
        libcxxDylib = darwin.libcxxDylibArm64Build;
        libcxxabiDylib = darwin.libcxxabiDylibArm64Build;
        foundation = darwin.foundationArm64Build;
        libz = darwin.libzDylibArm64Build;
        zlibDev = pkgs.zlib.dev;
      };
      combine = pkgs.callPackage ./combine.nix {
        inherit darwinCrossToolchain nativeLd appleSdk arch swiftRuntime;
        inherit (pkgs) llvmPackages_21 swiftPackages;
        libSystem = darwin.libSystemArm64Build;
        libobjc = darwin.libobjcArm64Build;
      };
      swiftOverlays = pkgs.callPackage ./swift-overlays.nix {
        inherit darwinCrossToolchain nativeLd appleSdk arch swiftRuntime combine;
        inherit (pkgs) llvmPackages_21 swiftPackages;
        libSystem = darwin.libSystemArm64Build;
        libobjc = darwin.libobjcArm64Build;
        corefoundation = darwin.coreFoundationArm64Build;
        foundation = darwin.foundationArm64Build;
        quartzcore = darwin.quartzCoreArm64Build;
      };
      libswiftUIKit = pkgs.callPackage ./libswiftuikit.nix {
        inherit darwinCrossToolchain nativeLd appleSdk arch swiftRuntime swiftOverlays combine;
        inherit (pkgs) llvmPackages_21 swiftPackages;
        libSystem = darwin.libSystemArm64Build;
        libobjc = darwin.libobjcArm64Build;
        corefoundation = darwin.coreFoundationArm64Build;
        foundation = darwin.foundationArm64Build;
        uikit = darwin.uiKitArm64Build;
      };
      swiftCryptoNetwork = pkgs.callPackage ./swift-crypto-network.nix {
        inherit darwinCrossToolchain nativeLd appleSdk arch swiftRuntime swiftOverlays combine;
        inherit (pkgs) llvmPackages_21 swiftPackages;
        libSystem = darwin.libSystemArm64Build;
        libobjc = darwin.libobjcArm64Build;
        libressl = darwin.libresslArm64eBuild;
      };
      libswiftAppKit = pkgs.callPackage ./libswiftappkit.nix {
        inherit darwinCrossToolchain nativeLd appleSdk arch swiftRuntime swiftOverlays combine;
        inherit (pkgs) llvmPackages_21 swiftPackages;
        libSystem = darwin.libSystemArm64Build;
        libobjc = darwin.libobjcArm64Build;
        corefoundation = darwin.coreFoundationArm64Build;
        foundation = darwin.foundationArm64Build;
        appkit = darwin.appKitArm64Build;
      };
      swiftui = pkgs.callPackage ./swiftui.nix {
        inherit darwinCrossToolchain nativeLd appleSdk arch swiftRuntime combine swiftOverlays;
        inherit (pkgs) llvmPackages_21 swiftPackages;
        libSystem = darwin.libSystemArm64Build;
        libobjc = darwin.libobjcArm64Build;
        corefoundation = darwin.coreFoundationArm64Build;
        foundation = darwin.foundationArm64Build;
        coregraphics = darwin.coreGraphicsArm64Build;
        skylight = darwin.skyLightArm64Build;
        quartzcore = darwin.quartzCoreArm64Build;
        appkit = darwin.appKitArm64Build;
        uikit = darwin.uiKitArm64Build;
      };
      accelerate = pkgs.callPackage ./accelerate.nix {
        inherit darwinCrossToolchain nativeLd appleSdk arch;
        libSystem = darwin.libSystemArm64Build;
        inherit (pkgs) openblas;
      };
      darwinSdk = pkgs.callPackage ./darwin-sdk.nix {
        inherit darwinCrossToolchain nativeLd appleSdk arch;
        libSystem = darwin.libSystemArm64Build;
        libobjc = darwin.libobjcArm64Build;
        libcxxDylib = darwin.libcxxDylibArm64Build;
        libcxxabiDylib = darwin.libcxxabiDylibArm64Build;
        foundation = darwin.foundationArm64Build;
        metal = darwin.metalArm64Build;
        quartzcore = darwin.quartzCoreArm64Build;
        gamecontroller = darwin.gameControllerArm64Build;
        security = darwin.securityArm64Build;
        systemConfiguration = darwin.systemConfigurationArm64Build;
        coreServices = darwin.coreServicesArm64Build;
        baseSystem = darwin.splitBaseSystemArm64VirtMinimalRelease;
        libz = darwin.libzDylibArm64Build;
        zlibDev = pkgs.zlib.dev;
        libbz2 = darwin.libbz2DylibArm64eBuild;
        bzip2Dev = pkgs.bzip2.dev;
        liblzma = darwin.liblzmaDylibArm64eBuild;
        xzDev = pkgs.xz.dev;
        libiconv = darwin.iconvArm64eBuild;
        expat = darwin.expatArm64eBuild;
        sqlite = darwin.sqliteDylibArm64eBuild;
        libedit = darwin.libeditArm64Build;
        ncurses = darwin.ncursesDylibArm64Build;
        libressl = darwin.libresslArm64eBuild;
        curl = darwin.curlArm64Build;
        nghttp2 = darwin.nghttp2Arm64eBuild;
        libutil = darwin.libutilArm64eBuild;
        xcselect = darwin.xcselectArm64eBuild;
        klAccelerate = accelerate;
        klLibffi = libffi;
        klLibxml2 = libxml2;
      };
      jq = pkgs.callPackage ./jq.nix {
        inherit darwinCrossToolchain nativeLd appleSdk arch;
        libSystem = darwin.libSystemArm64Build;
        inherit (pkgs) jq oniguruma;
      };
      openssh = pkgs.callPackage ./openssh.nix {
        inherit darwinCrossToolchain nativeLd appleSdk arch;
        libSystem = darwin.libSystemArm64Build;
        libz = darwin.libzDylibArm64Build;
        zlibDev = pkgs.zlib.dev;
        libressl = darwin.libresslArm64eBuild;
        inherit (pkgs) openssh;
      };
      bash = pkgs.callPackage ./bash.nix {
        inherit darwinCrossToolchain nativeLd appleSdk arch;
        libSystem = darwin.libSystemArm64Build;
        libiconv = darwin.iconvArm64eBuild;
        ncursesDylib = darwin.ncursesDylibArm64Build;
        inherit (pkgs) bash;
      };
      git = pkgs.callPackage ./git.nix {
        inherit darwinCrossToolchain nativeLd appleSdk arch;
        libSystem = darwin.libSystemArm64Build;
        libz = darwin.libzDylibArm64Build;
        zlibDev = pkgs.zlib.dev;
        libiconv = darwin.iconvArm64eBuild;
        expat = darwin.expatArm64eBuild;
        libressl = darwin.libresslArm64eBuild;
        curl = darwin.curlArm64Build;
        curlDev = pkgs.curl.dev;
        inherit (pkgs) git;
      };
      standard = pkgs.callPackage ./standard.nix {
        inherit darwinCrossToolchain arch libffi libxml2 python3;
      };
      packagesList = [
        libffi
        libxml2
        libxslt
        libarchive
        libpcre2
        libpcre
        libpcap
        libxar
        libpam
        python3
        swiftRuntime
        combine
        swiftOverlays
        swiftCryptoNetwork
        accelerate
        darwinSdk
        jq
        openssh
        standard
      ];
      copyleftCliPackagesList =
        [ bash ]
        # Base /usr/lib/libcurl.4.dylib is arm64-only, so git (which links libcurl
        # for HTTPS remotes) is built for arm64 only (runs on both arm64 and arm64e).
        ++ lib.optionals (arch == "arm64") [ git ];
      mkCatalog = name: list:
        let
          json = builtins.toJSON {
            inherit arch;
            packages = map (p: p.kl // { dir = "packages/${p.kl.name}"; }) list;
          };
          sourcePkgs = lib.filter (p: p ? correspondingSource) list;
        in
        pkgs.runCommand "kido-${name}-${arch}" {
          passthru = {
            inherit
              arch
              libffi
              libxml2
              libxslt
              libarchive
              libpcre2
              libpcre
              libpcap
              libxar
              libpam
              python3
              swiftRuntime
              combine
              swiftOverlays
              libswiftUIKit
              swiftCryptoNetwork
              libswiftAppKit
              swiftui
              accelerate
              darwinSdk
              jq
              openssh
              bash
              git
              standard
              ;
          };
        } ''
          mkdir -p "$out/packages"
          ${lib.concatMapStringsSep "\n" (p: ''
            ln -s "${p}" "$out/packages/${p.kl.name}"
          '') list}
          ${lib.optionalString (sourcePkgs != [ ]) ''
            mkdir -p "$out/sources"
            ${lib.concatMapStringsSep "\n" (p: ''
              ln -s "${p.correspondingSource}" "$out/sources/${p.kl.sourceDir}"
            '') sourcePkgs}
          ''}
          cat > "$out/manifest.json" <<'EOF'
${json}
EOF
          chmod 644 "$out/manifest.json"
        '';
      all = mkCatalog "kl-all" packagesList;
      cliCopyleft = mkCatalog "kl-cli-copyleft" copyleftCliPackagesList;
      allWithCli = mkCatalog "kl-all-with-cli" (packagesList ++ copyleftCliPackagesList);
    in
    {
      inherit
        libffi
        libxml2
        libxslt
        libarchive
        libpcre2
        libpcre
        libpcap
        libxar
        libpam
        python3
        swiftRuntime
        combine
        swiftOverlays
        libswiftUIKit
        swiftCryptoNetwork
        libswiftAppKit
        swiftui
        accelerate
        darwinSdk
        jq
        openssh
        bash
        git
        standard
        all
        cliCopyleft
        allWithCli
        ;
    };
in
{
  arm64 = mkSet "arm64";
  arm64e = mkSet "arm64e";
}
