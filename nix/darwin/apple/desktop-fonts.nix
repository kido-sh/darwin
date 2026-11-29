# SPDX-License-Identifier: Apache-2.0
# Copyright (c) 2026 The kido authors
#
# Open-source SIL OFL 1.1 desktop font layer for darwin:26.5-desktop.
# Kept separate from the ~31 MiB base darwin:26.5 image (zero Apple copyrighted fonts).
{ stdenv
, lib
, fetchurl
}:

let
  googleFontsRev = "5026800714d07231937d92eb4cceabf06e05d74e";
  inter = fetchurl {
    name = "Inter.ttf";
    url = "https://raw.githubusercontent.com/google/fonts/${googleFontsRev}/ofl/inter/Inter%5Bopsz%2Cwght%5D.ttf";
    hash = "sha256-KRYKgP9J3cqyyXcRJH4IsfqyekhKMpzouBPYINxVkDE=";
  };
  jetbrainsMono = fetchurl {
    name = "JetBrainsMono.ttf";
    url = "https://raw.githubusercontent.com/google/fonts/${googleFontsRev}/ofl/jetbrainsmono/JetBrainsMono%5Bwght%5D.ttf";
    hash = "sha256-SHFaQuwkLCHp8CaSiR4UfQIimaUuSNXkE+GpQhk//to=";
  };
  notoSansSC = fetchurl {
    name = "NotoSansSC-Regular.otf";
    url = "https://raw.githubusercontent.com/notofonts/noto-cjk/Sans2.004/Sans/SubsetOTF/SC/NotoSansSC-Regular.otf";
    hash = "sha256-+qbJ32UhFt3nidNRNZ89fl0ihaKyofBKLXJE33BtXqk=";
  };
  notoSansJP = fetchurl {
    name = "NotoSansJP-Regular.otf";
    url = "https://raw.githubusercontent.com/notofonts/noto-cjk/Sans2.004/Sans/SubsetOTF/JP/NotoSansJP-Regular.otf";
    hash = "sha256-3/cjulnVfRNnZKBLmy0DIFVE9814WnEUQtbS0IWsUHM=";
  };
in
stdenv.mkDerivation {
  pname = "kido-desktop-fonts";
  version = "2026.11";
  dontUnpack = true;
  dontBuild = true;

  installPhase = ''
    runHook preInstall
    mkdir -p "$out/System/Library/Fonts"
    cp ${inter} "$out/System/Library/Fonts/Inter.ttf"
    cp ${jetbrainsMono} "$out/System/Library/Fonts/JetBrainsMono.ttf"
    cp ${notoSansSC} "$out/System/Library/Fonts/NotoSansSC-Regular.otf"
    cp ${notoSansJP} "$out/System/Library/Fonts/NotoSansJP-Regular.otf"
    runHook postInstall
  '';

  dontFixup = true;

  meta = with lib; {
    description = "Open-source SIL OFL 1.1 EN/ZH/JA desktop fonts (Inter, JetBrains Mono, Noto Sans CJK SC/JP)";
    license = licenses.ofl;
    platforms = platforms.unix;
  };
}
