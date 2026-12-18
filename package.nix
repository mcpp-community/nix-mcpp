# mcpp — the prebuilt release, the same artifact install.sh and the AUR's
# mcpp-bin download. See README.md.
#
# The version and the hashes are not written here: they are read from
# release.json, which is the `mcpp-release.json` asset of a release, copied
# verbatim by scripts/update.sh. A release from mcpp 2026.12.19.1 on (manifest
# schema 2) is one openkal bundle for every host: mcpp is an ok image, which
# the bundle's launcher starts with this host's runner. An earlier release
# (schema 1) is a platform archive per host.
{
  lib,
  stdenvNoCC,
  fetchurl,
  makeWrapper,
}:

let
  release = lib.importJSON ./release.json;

  # A manifest schema this file was not written for fails here, by name,
  # rather than as a missing attribute further down.
  checkedRelease =
    assert lib.assertMsg (
      release.schema == 1 || release.schema == 2
    ) "release.json: schema ${toString release.schema} is not supported (expected 1 or 2)";
    release;

  isBundle = checkedRelease.schema == 2;

  # Schema 2: Nix system -> the bundle's host (its runner's directory) and the
  # architecture of the image the host runs.
  bundleKeys = {
    x86_64-linux = {
      host = "linux-x86_64";
      arch = "x86_64";
    };
    aarch64-linux = {
      host = "linux-aarch64";
      arch = "aarch64";
    };
    x86_64-darwin = {
      host = "macos-x86_64";
      arch = "x86_64";
    };
    aarch64-darwin = {
      host = "macos-aarch64";
      arch = "aarch64";
    };
  };

  # Schema 1: Nix system -> the (platform, arch) pair the manifest names an asset by.
  archiveKeys = {
    x86_64-linux = {
      platform = "linux";
      arch = "x86_64";
    };
    aarch64-linux = {
      platform = "linux";
      arch = "aarch64";
    };
    aarch64-darwin = {
      platform = "macos";
      arch = "arm64";
    };
  };

  bundle = lib.findFirst (
    a: (a.form or null) == "bundle"
  ) (throw "mcpp: release.json has no bundle") checkedRelease.assets;

  # The systems this release serves: the bundle's hosts that are Nix systems, or
  # the archives' three.
  assetKeys =
    if isBundle then
      lib.filterAttrs (_: key: builtins.elem key.host bundle.hosts) bundleKeys
    else
      archiveKeys;

  system = stdenvNoCC.hostPlatform.system;
  key = assetKeys.${system} or (throw "mcpp: no release asset for ${system}");
  asset =
    if isBundle then
      bundle
    else
      lib.findFirst (
        a: a.platform == key.platform && a.arch == key.arch
      ) (throw "mcpp: release.json has no ${key.platform}/${key.arch} asset") checkedRelease.assets;
in
stdenvNoCC.mkDerivation {
  pname = "mcpp";
  inherit (checkedRelease) version;

  src = fetchurl {
    url = "https://github.com/mcpp-community/mcpp/releases/download/${checkedRelease.tag}/${asset.name}";
    inherit (asset) sha256;
  };

  nativeBuildInputs = [ makeWrapper ];

  # Static upstream binaries: nothing to patch, and stripping a runner or the
  # bundled xlings would change a third-party artifact.
  dontConfigure = true;
  dontBuild = true;
  dontStrip = true;
  dontPatchELF = true;

  # The tree keeps the release layout under libexec: the bundle's launcher
  # finds the runner and the image beside it (bin/, libexec/okrun/<host>/,
  # lib/<arch>/), and an archive's mcpp finds the xlings it was released with
  # at registry/bin/xlings.
  #
  # The wrapper is not optional. mcpp takes the directory it was installed
  # into as its home, and a store path is read-only, so the first write would
  # fail. MCPP_HOME is pinned exactly as the AUR's mcpp-bin pins it
  # (tools/aur/mcpp-bin/mcpp.sh), and a value the user already exported wins;
  # an archive's mcpp is also told of its xlings.
  installPhase =
    if isBundle then
      ''
        runHook preInstall

        install -Dm755 bin/mcpp                           $out/libexec/mcpp/bin/mcpp
        install -Dm755 lib/${key.arch}/mcpp.oke              $out/libexec/mcpp/lib/${key.arch}/mcpp.oke
        install -Dm755 libexec/okrun/${key.host}/okrun       $out/libexec/mcpp/libexec/okrun/${key.host}/okrun
        install -Dm644 LICENSE                            $out/share/licenses/mcpp/LICENSE
        install -Dm644 README.md                          $out/share/doc/mcpp/README.md

        makeWrapper $out/libexec/mcpp/bin/mcpp $out/bin/mcpp \
          --run 'export MCPP_HOME="''${MCPP_HOME:-$HOME/.mcpp}"'

        runHook postInstall
      ''
    else
      ''
        runHook preInstall

        install -Dm755 bin/mcpp            $out/libexec/mcpp/bin/mcpp
        install -Dm755 registry/bin/xlings $out/libexec/mcpp/registry/bin/xlings
        install -Dm644 LICENSE             $out/share/licenses/mcpp/LICENSE
        install -Dm644 README.md           $out/share/doc/mcpp/README.md

        makeWrapper $out/libexec/mcpp/bin/mcpp $out/bin/mcpp \
          --run 'export MCPP_HOME="''${MCPP_HOME:-$HOME/.mcpp}"' \
          --run 'export MCPP_VENDORED_XLINGS="''${MCPP_VENDORED_XLINGS:-'"$out"'/libexec/mcpp/registry/bin/xlings}"'

        runHook postInstall
      '';

  # `--version` reads no home and writes nothing; it proves the program runs and
  # that the asset is the release the manifest names.
  doInstallCheck = true;
  installCheckPhase = ''
    runHook preInstallCheck
    out_version=$(HOME="$TMPDIR" $out/bin/mcpp --version)
    echo "$out_version"
    [ "$out_version" = "mcpp ${checkedRelease.version}" ]
    runHook postInstallCheck
  '';

  passthru = {
    inherit (checkedRelease) commit;
  };

  meta = {
    description = "Modern C++ build & package management tool (prebuilt binary)";
    homepage = "https://github.com/mcpp-community/mcpp";
    changelog = "https://github.com/mcpp-community/mcpp/releases/tag/${checkedRelease.tag}";
    license = lib.licenses.asl20;
    mainProgram = "mcpp";
    platforms = builtins.attrNames assetKeys;
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
  };
}
