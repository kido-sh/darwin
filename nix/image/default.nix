# The container image: the arm64 base system without a console login, the frameworks command-line
# tools link most, kido-agent, the release KC, and xnu-loader's arm64-virt EFI app on the ESP.
{ toolchain, darwin, kl ? null, kido, revision, nixpkgsRev, lastModifiedDate }:

let
  inherit (toolchain) pkgs;
  inherit (darwin)
    kernelSource
    appKitArm64Build
    certificatesBundleBuild
    compatStubsArm64eBuild
    coreGraphicsArm64Build
    coreServicesArm64Build
    coreTextArm64Build
    curlArm64Build
    desktopFontsBuild
    expatArm64eBuild
    gameControllerArm64Build
    serviceManagementArm64Build
    harfbuzzArm64Build
    iconvArm64eBuild
    ioSurfaceArm64Build
    kernelArm64VirtBuild
    kextsArm64Build
    libSystemArm64Build
    libobjcTrampolinesArm64Build
    libcompressionArm64Build
    libeditArm64Build
    libresslArm64eBuild
    libzDylibArm64Build
    libbz2DylibArm64eBuild
    liblzmaDylibArm64eBuild
    libutilArm64eBuild
    metalArm64Build
    metalInfoArm64Build
    knpuInfoArm64Build
    minatoArm64Build
    mioArm64Build
    ncursesDylibArm64Build
    nghttp2Arm64eBuild
    quartzCoreArm64Build
    securityArm64Build
    skyLightArm64Build
    sqliteDylibArm64eBuild
    splitBaseSystemArm64VirtMinimalRelease
    suiseiArm64Build
    swVersArm64Build
    systemConfigurationArm64Build
    toyboxArm64Build
    uiKitArm64Build
    uniformTypeIdentifiersArm64Build
    xcselectArm64eBuild
    yozoraArm64Build
    zshArm64Build
    ;
  agent = pkgs.callPackage ./agent.nix {
    inherit kido;
    inherit (toolchain) darwinCrossToolchain appleSdk;
    libSystem = libSystemArm64Build;
  };
  klBin = pkgs.callPackage ./kl.nix {
    inherit kido;
    inherit (toolchain) darwinCrossToolchain appleSdk;
    libSystem = libSystemArm64Build;
  };
  # the commit time, RFC 3339 in UTC
  created = with pkgs.lib; let d = lastModifiedDate; in
    "${substring 0 4 d}-${substring 4 2 d}-${substring 6 2 d}T${substring 8 2 d}:${substring 10 2 d}:${substring 12 2 d}Z";
  pinned = {
    curl = curlArm64Build;
    expat = expatArm64eBuild;
    libiconv = iconvArm64eBuild;
    libutil = libutilArm64eBuild;
    nghttp2 = nghttp2Arm64eBuild;
    sqlite = sqliteDylibArm64eBuild;
  };
  sbomSet = pkgs.callPackage ./sbom.nix {
    inherit kido revision nixpkgsRev created pinned;
    agent = agent.agent;
    kl = klBin.kl;
    libressl = libresslArm64eBuild;
    xcselect = xcselectArm64eBuild;
    swVers = swVersArm64Build;
    metalInfo = metalInfoArm64Build;
    knpuInfo = knpuInfoArm64Build;
    gnuEfiVersion = loaderPkgs.gnu-efi.version;
    llvmVersion = pkgs.llvmPackages_21.llvm.version;
  };
  notices = pkgs.callPackage ./notices.nix {
    inherit kido revision nixpkgsRev pinned;
    agent = agent.agent;
    kl = klBin.kl;
    libressl = libresslArm64eBuild;
    inherit (sbomSet) versionsJson;
  };
  # every image has this root filesystem uuid: uuid5 of https://github.com/kido-sh/darwin#root
  rootUUID = "260a2575-f263-5945-9d65-ddf2d4e215b2";
  loaderPkgs = pkgs.pkgsCross.aarch64-multiplatform;
  # xnu-loader as an arm64 Linux Image, for boot loaders that take a kernel (QEMU -kernel, VZLinuxBootLoader)
  loader = loaderPkgs.callPackage ../../loader/kernel/arm64.nix { platform = "generic"; };
  # the EFI application on the ESP
  xnuLoaderArm64 = loaderPkgs.callPackage ../../loader { arch = "aarch64"; platform = "qemuvirt"; };
  kcArm64ReleaseBuild = pkgs.callPackage ../toolchain/kc-arm64.nix {
    kernel = kernelArm64VirtBuild;
    inherit kernelSource;
    kexts = kextsArm64Build;
    kcTools = pkgs.callPackage ../../kc-tools { };
  };
  # SystemConfiguration for what links it, without configd, its plugins or ipconfig: a container's
  # address comes from its boot-args, and IPConfiguration would take en0 over with DHCP
  systemConfigurationNoConfigdArm64 = pkgs.runCommand "kido-systemconfiguration-no-configd-0.1" { } ''
    cp -a ${systemConfigurationArm64Build} $out
    chmod -R u+w $out
    rm -f $out/System/Library/LaunchDaemons/com.apple.configd.plist
    rm -r $out/usr/libexec/configd $out/usr/sbin/ipconfig $out/System/Library/SystemConfiguration
  '';
  # launchd's container settings: any uid, with or without a passwd entry, uses the system
  # bootstrap namespace, as no login session ever starts a per-user launchd in a container;
  # /tmp survives a restart and a commit, as in a container's writable layer
  containerLaunchdSettings = pkgs.runCommand "kido-container-launchd-settings-0.1" { } ''
    mkdir -p $out/private/var/db
    touch $out/private/var/db/.launchd_no_per_user $out/private/var/db/.launchd_keep_tmp
  '';
  # Default kl repository configuration and production 2-of-3 TUF root bootstrap.
  # os_version and os_build are left unset so kl reads ProductVersion and
  # ProductBuildVersion from SystemVersion.plist as a single source of truth,
  # and arch is detected from hw.optional.arm.FEAT_PAuth.
  klConfig = pkgs.runCommand "kido-kl-config-0.1" { nativeBuildInputs = [ pkgs.python3 ]; } ''
    mkdir -p $out/etc/kl
    install -m 644 ${./kl-root.1.json} $out/etc/kl/root.1.json
    python3 - "$out/etc/kl/root.1.json" <<'PY'
import json, os, sys

path = sys.argv[1]
st = os.lstat(path)
if os.path.islink(path) or st.st_size == 0 or st.st_size > 256 * 1024:
    raise SystemExit(f"ERROR: invalid kl root file size or type: {path} ({st.st_size} bytes)")
doc = json.loads(open(path, encoding="utf-8").read())
if doc.get("schema") != "kido-kl-root-envelope-v1":
    raise SystemExit(f"ERROR: unexpected kl root schema: {doc.get('schema')!r}")
sigs = doc.get("signatures")
if not isinstance(sigs, list) or len(sigs) == 0:
    raise SystemExit("ERROR: kl root envelope has no signatures")
if not isinstance(doc.get("payload"), str) or not doc["payload"]:
    raise SystemExit("ERROR: kl root envelope has empty payload")
PY
    cat > $out/etc/kl.conf <<'EOF'
repo = https://kl.kido.sh
kl_version = v1
channel = latest
root_bootstrap = /etc/kl/root.1.json
EOF
    chmod 644 $out/etc/kl.conf
  '';
  # no console login: a container is driven through its own agent, and without a console UART
  # (Virtualization.framework) the login's zsh spins in the console path and blocks shutdown
  containerBaseSystemArm64 = pkgs.runCommand "kido-basesystem-arm64-virt-container-0.1" { } ''
    cp -a ${splitBaseSystemArm64VirtMinimalRelease} $out
    chmod -R u+w $out
    rm $out/System/Library/LaunchDaemons/sh.kido.console-login.plist $out/usr/libexec/kido-console-login
    # libSystem's build-time staging for launchd and launchctl: XPC headers and static archives
    rm -r $out/pd-xpc-dev
  '';
  # the minimal release plus the frameworks command-line tools link most (adb: Security; curl:
  # SystemConfiguration; anything with gettext: CoreServices), for running macOS CLIs in a VM
  baseExtraPackages = [
    zshArm64Build iconvArm64eBuild toyboxArm64Build libobjcTrampolinesArm64Build
    securityArm64Build systemConfigurationNoConfigdArm64 coreServicesArm64Build compatStubsArm64eBuild metalArm64Build quartzCoreArm64Build uniformTypeIdentifiersArm64Build
    libzDylibArm64Build libbz2DylibArm64eBuild liblzmaDylibArm64eBuild libutilArm64eBuild
    xcselectArm64eBuild swVersArm64Build metalInfoArm64Build knpuInfoArm64Build
    ncursesDylibArm64Build libeditArm64Build curlArm64Build
    nghttp2Arm64eBuild expatArm64eBuild sqliteDylibArm64eBuild
    certificatesBundleBuild containerLaunchdSettings klConfig
    agent.root klBin.root
    libresslArm64eBuild
  ];
  rootfs = pkgs.callPackage ./rootfs.nix {
    baseSystem = containerBaseSystemArm64;
    extraPackages = baseExtraPackages;
    inherit notices;
  };
  # Swift 5 runtime/overlay image layer: adds Swift 5.10.1 stdlib,
  # clean-room Combine.framework, Catalyst UIKit.framework + libswiftUIKit,
  # and Darwin Swift overlays on top of the base rootfs.
  swiftExtraPackages = baseExtraPackages
    ++ [ uiKitArm64Build libcompressionArm64Build ]
    ++ pkgs.lib.optionals (kl != null) [
      kl.arm64.swiftRuntime
      kl.arm64.combine
      kl.arm64.swiftOverlays
      kl.arm64.libswiftUIKit
      kl.arm64.swiftCryptoNetwork
    ];
  swiftRootfs = pkgs.callPackage ./rootfs.nix {
    baseSystem = containerBaseSystemArm64;
    extraPackages = swiftExtraPackages;
    inherit notices;
  };
  # Desktop image layer: stacks Swift 5 runtime/overlays, HarfBuzz 15+ Slug,
  # SIL OFL 1.1 EN/ZH/JA fonts, IOSurface, Suisei, Yozora, SkyLight,
  # CoreGraphics, CoreText, AppKit, libswiftAppKit, SwiftUI, Minato compositor,
  # and Mio MCP server without bloating the slim base darwin:26.5 image.
  desktopExtraPackages = swiftExtraPackages ++ [
    harfbuzzArm64Build
    desktopFontsBuild
    ioSurfaceArm64Build
    suiseiArm64Build
    yozoraArm64Build
    skyLightArm64Build
    coreGraphicsArm64Build
    coreTextArm64Build
    gameControllerArm64Build
    serviceManagementArm64Build
    appKitArm64Build
    minatoArm64Build
    mioArm64Build
  ] ++ pkgs.lib.optionals (kl != null) [
    kl.arm64.libswiftAppKit
    kl.arm64.swiftui
  ];
  desktopNotices = pkgs.runCommand "kido-desktop-notices" { } ''
    cp -a ${notices} $out
    chmod -R u+w $out
    mkdir -p $out/usr/share/doc/kido-desktop-fonts $out/usr/share/doc/harfbuzz
    cp ${desktopFontsBuild}/usr/share/doc/kido-desktop-fonts/* $out/usr/share/doc/kido-desktop-fonts/
    cp ${harfbuzzArm64Build}/usr/share/doc/harfbuzz/COPYING $out/usr/share/doc/harfbuzz/COPYING
  '';
  desktopRootfs = pkgs.callPackage ./rootfs.nix {
    baseSystem = containerBaseSystemArm64;
    extraPackages = desktopExtraPackages;
    notices = desktopNotices;
  };
  mkDisk = rfs: pkgs.callPackage ./disk.nix {
    rootfs = rfs;
    kc = kcArm64ReleaseBuild;
    xnuLoader = xnuLoaderArm64;
    efiBinary = "BOOTAA64.EFI";
    espMB = 64;
    # an 8 GiB disk: the GPT's 1 MiB at each end, the ESP and the root
    rootMB = 8126;
    bootArgs = "serial=3 kido_rtc_wait=5 kido_rtc_delay=0 kido_quiet_wait=0";
    inherit rootUUID;
    # uuid5 of https://github.com/kido-sh/darwin#disk, #esp, #esp-volume and #hash-seed
    diskGUID = "da60a1e3-7a76-5799-a44a-22428bf733df";
    espGUID = "3eacb7ee-b798-5edd-8fd9-d73e6d9772c3";
    espVolumeId = "ac6a907e";
    hashSeed = "27d20f07-54f7-5b53-a57d-35cb5beb21f3";
  };
  disk = mkDisk rootfs;
  swiftDisk = mkDisk swiftRootfs;
  desktopDisk = mkDisk desktopRootfs;
  image = pkgs.callPackage ./bake.nix {
    kc = kcArm64ReleaseBuild;
    inherit loader disk rootUUID created;
  };
  swiftImage = pkgs.callPackage ./bake.nix {
    kc = kcArm64ReleaseBuild;
    disk = swiftDisk;
    inherit loader rootUUID created;
  };
  desktopImage = pkgs.callPackage ./bake.nix {
    kc = kcArm64ReleaseBuild;
    disk = desktopDisk;
    inherit loader rootUUID created;
  };
  oci = pkgs.callPackage ./oci.nix { inherit image created revision; };
  swiftOci = pkgs.callPackage ./oci.nix { image = swiftImage; inherit created revision; };
  desktopOci = pkgs.callPackage ./oci.nix { image = desktopImage; inherit created revision; };

in
{
  inherit loader rootfs disk image oci
    swiftRootfs swiftDisk swiftImage swiftOci
    desktopRootfs desktopDisk desktopImage desktopOci
    notices;
  inherit (agent) agent;
  inherit (klBin) kl;
  inherit (sbomSet) sbom versionsJson;
  kc = kcArm64ReleaseBuild;
}
