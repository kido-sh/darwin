# SPDX-License-Identifier: Apache-2.0
# Copyright (c) 2026 The kido authors
#
# Clean-room kl package recipe for CryptoKit.framework and libswiftNetwork.dylib.
# Built separately from swift-overlays.nix to stay modular and merge-isolated.
{ stdenv
, lib
, bash
, llvmPackages_21
, swiftPackages
, darwinCrossToolchain
, nativeLd
, libSystem
, libobjc
, libressl
, swiftRuntime
, swiftOverlays
, combine
, appleSdk
, targetTriple ? "arm64-apple-darwin20.4"
, arch ? "arm64"
}:

let
  t = "${darwinCrossToolchain}/bin/${targetTriple}";
  sdkBase = "${appleSdk}/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk";
  clang21 = llvmPackages_21.clang-unwrapped;
  lld21 = llvmPackages_21.lld;
  hostSwift = swiftPackages.swift-unwrapped;
  version = swiftRuntime.version;

  clangCpuFlags = lib.optionalString (arch == "arm64") "-mcpu=apple-a10";
  swiftCpuFlags = lib.optionalString (arch == "arm64") "-target-cpu apple-a10";
  useLd64 = arch == "arm64e";
  linkerBin = if useLd64 then "${nativeLd}/bin/ld" else "${lld21}/bin/ld64.lld";

  licenseText = builtins.path {
    path = ../../LICENSES/Apache-2.0.txt;
    name = "Apache-2.0.txt";
  };

  klMeta = {
    name = "swift-crypto-network";
    inherit version arch;
    license = "Apache-2.0";
    summary = "Clean-room Swift CryptoKit.framework and Network overlay (libswiftNetwork.dylib)";
    depends = [ "swift-runtime" "swift-overlays" ];
    paths = [
      "System/Library/Frameworks/CryptoKit.framework/Versions/A/CryptoKit"
      "System/Library/Frameworks/CryptoKit.framework/Versions/Current"
      "System/Library/Frameworks/CryptoKit.framework/CryptoKit"
      "usr/lib/swift/libswiftNetwork.dylib"
      "usr/share/doc/kl/swift-crypto-network"
    ];
  };
in
stdenv.mkDerivation {
  pname = "kido-kl-swift-crypto-network-${arch}";
  inherit version;

  src = ./swift-crypto-network;
  outputs = [ "out" "dev" ];

  dontConfigure = true;
  dontFixup = true;

  buildPhase = ''
    runHook preBuild

    mkdir -p "$TMPDIR/build" "$TMPDIR/ck-mod" "$TMPDIR/nw-mod" "$TMPDIR/fn-mod" "$TMPDIR/darwin-mod" "$TMPDIR/mods"

    cat > "$TMPDIR/darwin-mod/module.modulemap" <<'EOF'
module Darwin [system] {
  export *
}
EOF
    cp ${./swift-overlays/foundation_overlay_shim.h} "$TMPDIR/fn-mod/foundation_overlay_shim.h"
    cp ${./swift-overlays/foundation_module.modulemap} "$TMPDIR/fn-mod/module.modulemap"
    cp cryptokit_shim.h "$TMPDIR/ck-mod/cryptokit_shim.h"
    cp cryptokit_module.modulemap "$TMPDIR/ck-mod/module.modulemap"
    cp network_shim.h "$TMPDIR/nw-mod/network_shim.h"
    cp network_module.modulemap "$TMPDIR/nw-mod/module.modulemap"

    SWIFT_COMMON=(
      -frontend
      -target "${arch}-apple-macosx14.0"
      ${swiftCpuFlags}
      -enable-library-evolution
      -parse-as-library
      -O
      -warnings-as-errors
      -sdk "${sdkBase}"
      -I "${swiftRuntime.dev}/lib/swift/macosx"
      -I "${combine.dev}/lib/swift/macosx"
      -I "${swiftOverlays.dev}/lib/swift/macosx"
      -I "$TMPDIR/fn-mod"
      -I "$TMPDIR/darwin-mod"
      -file-prefix-map "$PWD=."
      -file-prefix-map "$TMPDIR=."
    )

    CC_COMPILE=(
      "${clang21}/bin/clang"
      -target "${arch}-apple-macosx14.0"
      ${clangCpuFlags}
      -Os -fPIC -fvisibility=hidden -fblocks -Wall -Wextra -Werror
      -isysroot "${sdkBase}"
      -isystem "${libSystem}/usr/include"
    )

    LINK_COMMON=(
      "${clang21}/bin/clang"
      -target "${arch}-apple-macosx14.0"
      ${clangCpuFlags}
      -dynamiclib
      --ld-path="${linkerBin}"
      -nostdlib
      -isysroot "${sdkBase}"
      -L"${swiftRuntime}/usr/lib/swift"
      -L"${swiftOverlays}/usr/lib/swift"
      -L"${libSystem}/usr/lib"
      -L"${libSystem}/usr/lib/system"
      -L"${libobjc}/usr/lib"
      -L"${libressl.dev}/lib"
      -L"${libressl}/usr/lib"
      ${lib.optionalString useLd64 ''-Wl,-dylib_file,/usr/lib/system/libdyld.dylib:"${libSystem}/usr/lib/system/libdyld.dylib"''}
      -Wl,-platform_version,macos,26.5,26.5
      -Wl,-fixup_chains
      -Wl,-dead_strip_dylibs
      -Qunused-arguments
    )

    # 1. CryptoKit.framework
    "${hostSwift}/bin/swift-frontend" "''${SWIFT_COMMON[@]}" \
      -module-name CryptoKit \
      -I "$TMPDIR/ck-mod" \
      -emit-module -emit-module-path "$TMPDIR/mods/CryptoKit.swiftmodule" \
      -c CryptoKitOverlay.swift \
      -o "$TMPDIR/build/CryptoKitOverlay.o"
    "''${CC_COMPILE[@]}" \
      -isystem "${libressl.dev}/include" \
      -I "$TMPDIR/ck-mod" \
      -c cryptokit_helpers.c -o "$TMPDIR/build/cryptokit_helpers.o"
    "''${LINK_COMMON[@]}" \
      -Wl,-install_name,/System/Library/Frameworks/CryptoKit.framework/Versions/A/CryptoKit \
      -Wl,-compatibility_version,1.0.0 \
      -Wl,-current_version,1.0.0 \
      "$TMPDIR/build/CryptoKitOverlay.o" \
      "$TMPDIR/build/cryptokit_helpers.o" \
      -lswiftCore -lswiftFoundation -lcrypto -lSystem \
      -o "$TMPDIR/build/CryptoKit"

    # 2. libswiftNetwork.dylib
    "${hostSwift}/bin/swift-frontend" "''${SWIFT_COMMON[@]}" \
      -module-name Network \
      -I "$TMPDIR/nw-mod" \
      -emit-module -emit-module-path "$TMPDIR/mods/Network.swiftmodule" \
      -c NetworkOverlay.swift \
      -o "$TMPDIR/build/NetworkOverlay.o"
    "''${CC_COMPILE[@]}" -x objective-c -fno-objc-arc \
      -isystem "${libobjc}/usr/include" \
      -c network_helpers.m -o "$TMPDIR/build/network_helpers.o"
    "''${CC_COMPILE[@]}" -c force_load_network.c -o "$TMPDIR/build/force_load_network.o"
    "''${LINK_COMMON[@]}" \
      -Wl,-install_name,/usr/lib/swift/libswiftNetwork.dylib \
      -Wl,-compatibility_version,1.0.0 \
      -Wl,-current_version,5812.121.1 \
      "$TMPDIR/build/NetworkOverlay.o" \
      "$TMPDIR/build/network_helpers.o" \
      "$TMPDIR/build/force_load_network.o" \
      -lswiftCore -lswiftDarwin -lswiftFoundation -lobjc -lSystem \
      -o "$TMPDIR/build/libswiftNetwork.dylib"

    # Verify ABI symbol coverage on CryptoKit and libswiftNetwork.
    "${t}-nm" -gUj "$TMPDIR/build/CryptoKit" > "$TMPDIR/ck.syms"
    for sym in \
      '_$s9CryptoKit12HashFunctionP6update13bufferPointerySW_tFTj' \
      '_$s9CryptoKit12HashFunctionP8finalize6DigestQzyFTj' \
      '_$s9CryptoKit12HashFunctionPxycfCTj' \
      '_$s9CryptoKit12SHA256DigestV10Foundation15ContiguousBytesAAMc' \
      '_$s9CryptoKit12SHA256DigestVMa' \
      '_$s9CryptoKit12SHA256DigestVMn' \
      '_$s9CryptoKit12SHA256DigestVSTAAMc' \
      '_$s9CryptoKit12SymmetricKeyV15withUnsafeBytesyxxSWKXEKlF' \
      '_$s9CryptoKit12SymmetricKeyV4dataACx_tc10Foundation15ContiguousBytesRzlufC' \
      '_$s9CryptoKit12SymmetricKeyVMa' \
      '_$s9CryptoKit12SymmetricKeyVMn' \
      '_$s9CryptoKit24HashedAuthenticationCodeVMn' \
      '_$s9CryptoKit24HashedAuthenticationCodeVyxG10Foundation15ContiguousBytesAAMc' \
      '_$s9CryptoKit4HKDFV9deriveKey05inputE8Material4salt4info15outputByteCountAA09SymmetricE0VAJ_qd__qd_0_Sit10Foundation12DataProtocolRd__AkLRd_0_r0_lFZ' \
      '_$s9CryptoKit4HMACV18authenticationCode3for5usingAA020HashedAuthenticationE0VyxGqd___AA12SymmetricKeyVt10Foundation12DataProtocolRd__lFZ' \
      '_$s9CryptoKit4HMACV25isValidAuthenticationCode_14authenticating5usingSbqd___qd_0_AA12SymmetricKeyVt10Foundation15ContiguousBytesRd__AI12DataProtocolRd_0_r0_lFZ' \
      '_$s9CryptoKit4P256O12KeyAgreementO06PublicD0V18x963Representation10Foundation4DataVvg' \
      '_$s9CryptoKit4P256O12KeyAgreementO06PublicD0VMa' \
      '_$s9CryptoKit4P256O12KeyAgreementO07PrivateD0V06publicD0AE06PublicD0Vvg' \
      '_$s9CryptoKit4P256O12KeyAgreementO07PrivateD0V17rawRepresentationAGx_tKc10Foundation15ContiguousBytesRzlufC' \
      '_$s9CryptoKit4P256O12KeyAgreementO07PrivateD0VMa' \
      '_$s9CryptoKit4P256O12KeyAgreementO07PrivateD0VMn' \
      '_$s9CryptoKit4P256O7SigningO10PrivateKeyV06publicF0AE06PublicF0Vvg' \
      '_$s9CryptoKit4P256O7SigningO10PrivateKeyV17rawRepresentation10Foundation4DataVvg' \
      '_$s9CryptoKit4P256O7SigningO10PrivateKeyV17rawRepresentationAGx_tKc10Foundation15ContiguousBytesRzlufC' \
      '_$s9CryptoKit4P256O7SigningO10PrivateKeyV20compactRepresentableAGSb_tcfC' \
      '_$s9CryptoKit4P256O7SigningO10PrivateKeyV9signature3forAE14ECDSASignatureVx_tK10Foundation12DataProtocolRzlF' \
      '_$s9CryptoKit4P256O7SigningO10PrivateKeyVMa' \
      '_$s9CryptoKit4P256O7SigningO10PrivateKeyVMn' \
      '_$s9CryptoKit4P256O7SigningO14ECDSASignatureV17derRepresentation10Foundation4DataVvg' \
      '_$s9CryptoKit4P256O7SigningO14ECDSASignatureVMa' \
      '_$s9CryptoKit4P256O7SigningO9PublicKeyV17derRepresentation10Foundation4DataVvg' \
      '_$s9CryptoKit4P256O7SigningO9PublicKeyVMa' \
      '_$s9CryptoKit6SHA256V6update13bufferPointerySW_tF' \
      '_$s9CryptoKit6SHA256V8finalizeAA0C6DigestVyF' \
      '_$s9CryptoKit6SHA256VAA12HashFunctionAAMc' \
      '_$s9CryptoKit6SHA256VACycfC' \
      '_$s9CryptoKit6SHA256VMa' \
      '_$s9CryptoKit6SHA256VMn'; do
      grep -Fxq "$sym" "$TMPDIR/ck.syms" || {
        echo "missing expected CryptoKit symbol $sym" >&2
        exit 1
      }
    done

    "${t}-nm" -gUj "$TMPDIR/build/libswiftNetwork.dylib" > "$TMPDIR/nw.syms"
    for sym in \
      '_$s7Network10NWEndpointO2eeoiySbAC_ACtFZ' \
      '_$s7Network10NWEndpointO4HostO13stringLiteralAESS_tcfC' \
      '_$s7Network10NWEndpointO4HostO4ipv4yAeA11IPv4AddressVcAEmFWC' \
      '_$s7Network10NWEndpointO4HostO4ipv6yAeA11IPv6AddressVcAEmFWC' \
      '_$s7Network10NWEndpointO4HostO4nameyAESS_AA11NWInterfaceVSgtcAEmFWC' \
      '_$s7Network10NWEndpointO4HostOMa' \
      '_$s7Network10NWEndpointO4HostOMn' \
      '_$s7Network10NWEndpointO4HostOyAESScfC' \
      '_$s7Network10NWEndpointO4PortV3anyAEvgZ' \
      '_$s7Network10NWEndpointO4PortV8rawValueAESgs6UInt16V_tcfC' \
      '_$s7Network10NWEndpointO4PortV8rawValues6UInt16Vvg' \
      '_$s7Network10NWEndpointO4PortVMa' \
      '_$s7Network10NWEndpointO4PortVMn' \
      '_$s7Network10NWEndpointO7serviceyACSS_S2SAA11NWInterfaceVSgtcACmFWC' \
      '_$s7Network10NWEndpointO8hostPortyA2C4HostO_AC0D0VtcACmFWC' \
      '_$s7Network10NWEndpointOMa' \
      '_$s7Network10NWEndpointOMn' \
      '_$s7Network10NWEndpointOSQAAMc' \
      '_$s7Network10NWListenerC18stateUpdateHandleryAC5StateOcSgvs' \
      '_$s7Network10NWListenerC20newConnectionHandleryAA12NWConnectionCcSgvs' \
      '_$s7Network10NWListenerC4portAA10NWEndpointO4PortVSgvg' \
      '_$s7Network10NWListenerC5StateO5readyyA2EmFWC' \
      '_$s7Network10NWListenerC5StateO6failedyAeA7NWErrorOcAEmFWC' \
      '_$s7Network10NWListenerC5StateO7waitingyAeA7NWErrorOcAEmFWC' \
      '_$s7Network10NWListenerC5StateO9cancelledyA2EmFWC' \
      '_$s7Network10NWListenerC5StateOMa' \
      '_$s7Network10NWListenerC5start5queueySo012OS_dispatch_D0C_tF' \
      '_$s7Network10NWListenerC5using2onAcA12NWParametersC_AA10NWEndpointO4PortVtKcfc' \
      '_$s7Network10NWListenerC6cancelyyF' \
      '_$s7Network10NWListenerC7ServiceV4name4type6domain9txtRecordAESSSg_SSAJ10Foundation4DataVSgtcfC' \
      '_$s7Network10NWListenerC7ServiceVMa' \
      '_$s7Network10NWListenerC7ServiceVMn' \
      '_$s7Network10NWListenerC7serviceAC7ServiceVSgvs' \
      '_$s7Network10NWListenerCMa' \
      '_$s7Network10NWListenerCMn' \
      '_$s7Network11IPv4AddressV8rawValue10Foundation4DataVvg' \
      '_$s7Network11IPv4AddressVMa' \
      '_$s7Network11IPv4AddressVMn' \
      '_$s7Network11IPv4AddressVSQAAMc' \
      '_$s7Network11IPv4AddressVyACSgSScfC' \
      '_$s7Network11IPv6AddressV8rawValue10Foundation4DataVvg' \
      '_$s7Network11IPv6AddressVMa' \
      '_$s7Network11NWInterfaceV13InterfaceTypeO5otheryA2EmFWC' \
      '_$s7Network11NWInterfaceV13InterfaceTypeO8cellularyA2EmFWC' \
      '_$s7Network11NWInterfaceV13InterfaceTypeOMa' \
      '_$s7Network11NWInterfaceV13InterfaceTypeOMn' \
      '_$s7Network11NWInterfaceV4nameSSvg' \
      '_$s7Network11NWInterfaceVMa' \
      '_$s7Network11NWInterfaceVMn' \
      '_$s7Network11NWTXTRecordVMa' \
      '_$s7Network11NWTXTRecordVySSSgSScig' \
      '_$s7Network12NWConnectionC11currentPathAA6NWPathVSgvg' \
      '_$s7Network12NWConnectionC11forceCancelyyF' \
      '_$s7Network12NWConnectionC14ContentContextC14defaultMessageAEvgZ' \
      '_$s7Network12NWConnectionC14ContentContextCMa' \
      '_$s7Network12NWConnectionC14SendCompletionO10idempotentyA2EmFWC' \
      '_$s7Network12NWConnectionC14SendCompletionO16contentProcessedyAEyAA7NWErrorOSgccAEmFWC' \
      '_$s7Network12NWConnectionC14SendCompletionOMa' \
      '_$s7Network12NWConnectionC18stateUpdateHandleryAC5StateOcSgvs' \
      '_$s7Network12NWConnectionC2to5usingAcA10NWEndpointO_AA12NWParametersCtcfc' \
      '_$s7Network12NWConnectionC4host4port5usingAcA10NWEndpointO4HostO_AH4PortVAA12NWParametersCtcfC' \
      '_$s7Network12NWConnectionC4send7content0D7Context10isComplete10completiony10Foundation4DataVSg_AC07ContentE0CSbAC14SendCompletionOtF' \
      '_$s7Network12NWConnectionC5StateO5readyyA2EmFWC' \
      '_$s7Network12NWConnectionC5StateO6failedyAeA7NWErrorOcAEmFWC' \
      '_$s7Network12NWConnectionC5StateO7waitingyAeA7NWErrorOcAEmFWC' \
      '_$s7Network12NWConnectionC5StateO9cancelledyA2EmFWC' \
      '_$s7Network12NWConnectionC5StateOMa' \
      '_$s7Network12NWConnectionC5start5queueySo012OS_dispatch_D0C_tF' \
      '_$s7Network12NWConnectionC6cancelyyF' \
      '_$s7Network12NWConnectionC7receive23minimumIncompleteLength07maximumF010completionySi_Siy10Foundation4DataVSg_AC14ContentContextCSgSbAA7NWErrorOSgtctF' \
      '_$s7Network12NWConnectionC8endpointAA10NWEndpointOvg' \
      '_$s7Network12NWConnectionC8metadata10definitionAA18NWProtocolMetadataCSgAA0E10DefinitionC_tF' \
      '_$s7Network12NWConnectionCMa' \
      '_$s7Network12NWConnectionCMn' \
      '_$s7Network12NWParametersC013includePeerToD0Sbvs' \
      '_$s7Network12NWParametersC21requiredLocalEndpointAA10NWEndpointOSgvs' \
      '_$s7Network12NWParametersC23allowLocalEndpointReuseSbvs' \
      '_$s7Network12NWParametersC24prohibitedInterfaceTypesSayAA11NWInterfaceV0D4TypeOGSgvs' \
      '_$s7Network12NWParametersC3tcpACvgZ' \
      '_$s7Network12NWParametersC3tls3tcpAcA13NWProtocolTLSC7OptionsCSg_AA0E3TCPCAHCtcfC' \
      '_$s7Network12NWParametersCACycfc' \
      '_$s7Network12NWParametersCMa' \
      '_$s7Network13NWPathMonitorC17pathUpdateHandleryAA0B0VcSgvg' \
      '_$s7Network13NWPathMonitorC17pathUpdateHandleryAA0B0VcSgvs' \
      '_$s7Network13NWPathMonitorC5start5queueySo012OS_dispatch_E0C_tF' \
      '_$s7Network13NWPathMonitorC6cancelyyF' \
      '_$s7Network13NWPathMonitorCACycfc' \
      '_$s7Network13NWPathMonitorCMa' \
      '_$s7Network13NWPathMonitorCMn' \
      '_$s7Network13NWProtocolTCPC7OptionsC13keepaliveIdleSivsTj' \
      '_$s7Network13NWProtocolTCPC7OptionsC14keepaliveCountSivsTj' \
      '_$s7Network13NWProtocolTCPC7OptionsC15enableKeepaliveSbvsTj' \
      '_$s7Network13NWProtocolTCPC7OptionsC17connectionTimeoutSivsTj' \
      '_$s7Network13NWProtocolTCPC7OptionsC17keepaliveIntervalSivsTj' \
      '_$s7Network13NWProtocolTCPC7OptionsC18connectionDropTimeSivsTj' \
      '_$s7Network13NWProtocolTCPC7OptionsC7noDelaySbvsTj' \
      '_$s7Network13NWProtocolTCPC7OptionsCAEycfc' \
      '_$s7Network13NWProtocolTCPC7OptionsCMa' \
      '_$s7Network13NWProtocolTLSC10definitionAA0B10DefinitionCvgZ' \
      '_$s7Network13NWProtocolTLSC7OptionsC016securityProtocolD0So23OS_sec_protocol_options_pvgTj' \
      '_$s7Network13NWProtocolTLSC7OptionsCAEycfc' \
      '_$s7Network13NWProtocolTLSC7OptionsCMa' \
      '_$s7Network13NWProtocolTLSC8MetadataC016securityProtocolD0So24OS_sec_protocol_metadata_pvgTj' \
      '_$s7Network13NWProtocolTLSC8MetadataCMa' \
      '_$s7Network13NWProtocolTLSCMa' \
      '_$s7Network6NWPathV14remoteEndpointAA10NWEndpointOSgvg' \
      '_$s7Network6NWPathV19availableInterfacesSayAA11NWInterfaceVGvg' \
      '_$s7Network6NWPathV6StatusO2eeoiySbAE_AEtFZ' \
      '_$s7Network6NWPathV6StatusO9satisfiedyA2EmFWC' \
      '_$s7Network6NWPathV6StatusOMa' \
      '_$s7Network6NWPathV6statusAC6StatusOvg' \
      '_$s7Network6NWPathVMa' \
      '_$s7Network6NWPathVMn' \
      '_$s7Network7NWErrorO5posixyAC6Darwin14POSIXErrorCodeOcACmFWC' \
      '_$s7Network7NWErrorOMa' \
      '_$s7Network7NWErrorOMn' \
      '_$s7Network7NWErrorOSQAAMc' \
      '_$s7Network7NWErrorOs5ErrorAAMc' \
      '_$s7Network9NWBrowserC10DescriptorO20bonjourWithTXTRecordyAESS_SSSgtcAEmFWC' \
      '_$s7Network9NWBrowserC10DescriptorOMa' \
      '_$s7Network9NWBrowserC18stateUpdateHandleryAC5StateOcSgvs' \
      '_$s7Network9NWBrowserC27browseResultsChangedHandleryShyAC6ResultVG_ShyAF6ChangeOGtcSgvs' \
      '_$s7Network9NWBrowserC3for5usingA2C10DescriptorO_AA12NWParametersCtcfc' \
      '_$s7Network9NWBrowserC5StateO6failedyAeA7NWErrorOcAEmFWC' \
      '_$s7Network9NWBrowserC5StateOMa' \
      '_$s7Network9NWBrowserC5start5queueySo012OS_dispatch_D0C_tF' \
      '_$s7Network9NWBrowserC6ResultV8MetadataO7bonjouryAgA11NWTXTRecordVcAGmFWC' \
      '_$s7Network9NWBrowserC6ResultV8MetadataOMa' \
      '_$s7Network9NWBrowserC6ResultV8endpointAA10NWEndpointOvg' \
      '_$s7Network9NWBrowserC6ResultV8metadataAE8MetadataOvg' \
      '_$s7Network9NWBrowserC6ResultVMa' \
      '_$s7Network9NWBrowserC6cancelyyF' \
      '_$s7Network9NWBrowserCMa' \
      '_$s7Network9NWBrowserCMn' \
      '__swift_FORCE_LOAD_$_swiftNetwork'; do
      grep -Fxq "$sym" "$TMPDIR/nw.syms" || {
        echo "missing expected libswiftNetwork symbol $sym" >&2
        exit 1
      }
    done

    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    mkdir -p "$out/System/Library/Frameworks/CryptoKit.framework/Versions/A" \
             "$out/usr/lib/swift" \
             "$out/usr/share/doc/kl/swift-crypto-network"
    mkdir -p "$dev/lib/swift/macosx"

    install -Dm755 "$TMPDIR/build/CryptoKit" \
      "$out/System/Library/Frameworks/CryptoKit.framework/Versions/A/CryptoKit"
    ln -sf A "$out/System/Library/Frameworks/CryptoKit.framework/Versions/Current"
    ln -sf Versions/Current/CryptoKit "$out/System/Library/Frameworks/CryptoKit.framework/CryptoKit"

    install -Dm755 "$TMPDIR/build/libswiftNetwork.dylib" \
      "$out/usr/lib/swift/libswiftNetwork.dylib"
    ln -s "$out/usr/lib/swift/libswiftNetwork.dylib" "$dev/lib/swift/macosx/libswiftNetwork.dylib"

    for bin in \
      "$out/System/Library/Frameworks/CryptoKit.framework/Versions/A/CryptoKit" \
      "$out/usr/lib/swift/libswiftNetwork.dylib"; do
      if LC_ALL=C grep -qF '/nix/store/' "$bin"; then
        echo "ERROR: /nix/store/ path leaked into $bin" >&2
        exit 1
      fi
    done

    for mod in CryptoKit Network; do
      mkdir -p "$dev/lib/swift/macosx/$mod.swiftmodule"
      cp "$TMPDIR/mods/$mod.swiftmodule" "$dev/lib/swift/macosx/$mod.swiftmodule/${arch}-apple-macos.swiftmodule"
    done

    install -Dm644 "${licenseText}" "$out/usr/share/doc/kl/swift-crypto-network/LICENSE"

    "${bash}/bin/bash" ${./check-gates.sh} \
      --root "$out" \
      --pkg-name swift-crypto-network \
      --arch "${arch}" \
      --license "${klMeta.license}" \
      --base-dylibs ${./base-dylibs.txt} \
      --otool "${t}-otool" \
      --objdump "${t}-objdump" \
      --allowed-dep /usr/lib/swift/libswiftCore.dylib \
      --allowed-dep /usr/lib/swift/libswiftDarwin.dylib \
      --allowed-dep /usr/lib/swift/libswiftFoundation.dylib

    runHook postInstall
  '';

  passthru = {
    kl = klMeta;
  };

  meta = with lib; {
    description = "Clean-room Swift CryptoKit.framework and Network overlay (${arch})";
    license = licenses.asl20;
    platforms = platforms.unix;
  };
}
