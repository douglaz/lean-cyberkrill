{
  description = "lean-cyberkrill: Bitcoin, Lightning and Fedimint libraries for Lean 4, and the cyberkrill CLI";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
  inputs.lean4-cli = {
    url = "github:leanprover/lean4-cli/c24fe6078c630e89b489bffe59b3e20ac30d12c8";
    flake = false;
  };
  inputs.wycheproof = {
    url = "github:C2SP/wycheproof/7a325932231bd7a724c791c8b0d65ea4d6d2f435";
    flake = false;
  };

  inputs.augur-src = {
    url = "github:douglaz/bitcoin-augur-rust/8b7b0cd1cfd8cc7b3d8f8f8fea039c40b1fe1081";
    flake = false;
  };

  outputs = { self, nixpkgs, wycheproof, lean4-cli, augur-src }:
    let
      system = "x86_64-linux";
      pkgs = nixpkgs.legacyPackages.${system};
      releaseVersion = "1.7.0";
      # Tools for disposable regtest nodes, separate from the release and default checks.
      recordingPkgs = import nixpkgs {
        inherit system;
        config = { permittedInsecurePackages = []; allowInsecurePredicate = _: false; };
      };
      cc = pkgs.stdenv.cc;

      # The official Lean v4.37.1 release, patched the way nixpkgs' elan patches toolchains:
      # set the ELF interpreter, and route lake/leanc through nix's cc so linking honours NIX_LDFLAGS.
      # The toolchain's link flags still name -lssl -lcrypto; they resolve to its own static
      # archives, from which nothing here takes a member (packages/no_openssl.c,
      # scripts/check-native-deps.sh).
      lean = pkgs.stdenv.mkDerivation {
        pname = "lean4-bin";
        version = "4.37.1";
        src = pkgs.fetchurl {
          url = "https://github.com/leanprover/lean4/releases/download/v4.37.1/lean-4.37.1-linux.tar.zst";
          hash = "sha256-3TVNjxJBTePKnFMpDHDDj0JyvW1sm2Wdok/TQ4hzvqE=";
        };
        nativeBuildInputs = [ pkgs.zstd pkgs.patchelf ];
        dontConfigure = true;
        dontBuild = true;
        dontStrip = true;
        dontPatchELF = true;
        installPhase = ''
          mkdir -p $out
          cp -r . $out
          cd $out/bin
          for f in *; do
            # Skip scripts and statically linked binaries (no interpreter to replace).
            if patchelf --print-interpreter "$f" >/dev/null 2>&1; then
              patchelf --set-interpreter "$(cat ${cc}/nix-support/dynamic-linker)" "$f"
            fi
          done
          mv lake lake.orig
          mv leanc leanc.orig
          cat > cc <<EOF
          #!${pkgs.runtimeShell}
          exec ${cc}/bin/cc "\$@" -L$out/lib
          EOF
          cat > lake <<EOF
          #!${pkgs.runtimeShell}
          LEAN_CC="\''${LEAN_CC:-$out/bin/cc}" exec -a "\$0" $out/bin/lake.orig "\$@"
          EOF
          cat > leanc <<EOF
          #!${pkgs.runtimeShell}
          LEAN_CC="\''${LEAN_CC:-$out/bin/cc}" exec -a "\$0" $out/bin/leanc.orig "\$@" -L$out/lib
          EOF
          chmod +x cc lake leanc
          ln -sf ${cc}/bin/ar llvm-ar
        '';
      };

      # Every package, in dependency order; the app comes last.
      lakePackages = [ "sha256" "secp256k1" "bitcoin" "lightning" "fedimint-invite" "http-rust" "cyberkrill" ];

      # The repository's Rust code (rust/, one Cargo workspace): secp256k1's signing over
      # k256, and http-rust's HTTP(S) over ureq and rustls with ring plus the app's file writers.
      # Cargo.lock pins every crate; each is a fixed-output fetch, so the build itself is offline.
      # It installs three static libraries: liblck_secp.a (the secp256k1 package alone),
      # liblck_http.a (http-rust alone) and liblck_native.a (both, for the app). An executable links
      # one Rust static library at most; the two lakefiles choose (rust/Cargo.toml). One build for
      # glibc (the default package and the dev shell), one for musl (the static release).
      nativeRustLib = rustPlatform: rustPlatform.buildRustPackage {
        pname = "lck-native";
        version = releaseVersion;
        src = pkgs.lib.fileset.toSource {
          root = ./rust;
          fileset = pkgs.lib.fileset.unions (map (f: ./rust + "/${f}") [
            "Cargo.toml" "Cargo.lock" "secp" "http" "lck-secp" "lck-http" "lck-native"
          ]);
        };
        cargoLock.lockFile = ./rust/Cargo.lock;
        cargoTestFlags = [ "-p" "lck-secp-core" ];
        installPhase = ''
          runHook preInstall
          for name in lck_secp lck_http lck_native; do
            lib=$(find target -path "*/release/lib$name.a")
            [ "$(echo "$lib" | wc -l)" = 1 ] || { echo "expected one lib$name.a: $lib" >&2; exit 1; }
            install -Dm644 "$lib" $out/lib/lib$name.a
          done
          runHook postInstall
        '';
        # Archives: no store path inside, not even a crate source path in a panic message.
        allowedReferences = [ ];
      };
      lckNative = nativeRustLib pkgs.rustPlatform;
      lckNativeStatic = nativeRustLib pkgs.pkgsStatic.rustPlatform;

      wycheproofJson = "${wycheproof}/testvectors_v1/ecdsa_secp256k1_sha256_p1363_test.json";
      wycheproofDigests = pkgs.runCommand "secp256k1-verify-digests" {
        nativeBuildInputs = [ pkgs.python3 ];
      } ''
        python3 -I - "${wycheproofJson}" "$out" <<'PY'
        import hashlib
        import json
        import sys
        with open(sys.argv[1]) as source, open(sys.argv[2], "w") as output:
            for group in json.load(source)["testGroups"]:
                for test in group["tests"]:
                    digest = hashlib.sha256(bytes.fromhex(test["msg"])).hexdigest()
                    output.write(f"{test['tcId']} {digest}\n")
        PY
      '';

      ffiEnvironment = {
        LEAN4_CLI_DIR = "${lean4-cli}";
        WYCHEPROOF_JSON = wycheproofJson;
        WYCHEPROOF_DER_JSON = "${wycheproof}/testvectors_v1/ecdsa_secp256k1_sha256_test.json";
        WYCHEPROOF_DIGESTS = "${wycheproofDigests}";
        LCK_NATIVE_LIB_DIR = "${lckNative}/lib";
      };

      # The app's sources, for the default build and the static one.
      appSource = pkgs.lib.fileset.toSource {
        root = ./.;
        # The VM suite's files are not part of the app's build.
        fileset = pkgs.lib.fileset.unions [
          ./lean-toolchain ./packages (pkgs.lib.fileset.difference ./scripts ./scripts/vm-suite)
        ];
      };

      cyberkrill = pkgs.stdenv.mkDerivation (ffiEnvironment // {
        pname = "cyberkrill";
        version = releaseVersion;
        src = appSource;
        # lake check refuses to start unless `which` finds git, though every dependency here is a path.
        nativeBuildInputs = [ lean pkgs.glibc.bin pkgs.binutils pkgs.python3 pkgs.openssl pkgs.gitMinimal pkgs.which ];
        buildPhase = ''
          export HOME=$TMPDIR
          mkdir -p packages/cyberkrill/.lake/packages
          cp -r ${lean4-cli} packages/cyberkrill/.lake/packages/Cli
          chmod -R u+w packages/cyberkrill/.lake/packages/Cli
          for p in ${pkgs.lib.concatStringsSep " " lakePackages}; do
            (cd packages/$p && lake build --wfail && lake test)
          done
          bash scripts/check-native-deps.sh packages/cyberkrill/.lake/build/bin/cyberkrill
          bash scripts/check-native-deps.sh --package http-rust packages/http-rust/.lake/build/bin/HttpRustTests
          bash scripts/check-native-deps.sh --package secp256k1 packages/secp256k1/.lake/build/bin/Secp256k1Tests
          bash scripts/test-static-link-trace.sh
          bash scripts/check-proof-bar.sh
        '';
        # The app alone goes to $out. The two suite executables get an output of their own, so
        # the default package holds nothing but `cyberkrill`.
        outputs = [ "out" "suites" ];
        installPhase = ''
          install -Dm755 packages/cyberkrill/.lake/build/bin/cyberkrill $out/bin/cyberkrill
          for suite in cyberkrill-local-suite cyberkrill-live-suite; do
            install -Dm755 packages/cyberkrill/.lake/build/bin/$suite $suites/bin/$suite
          done
          $out/bin/cyberkrill version
        '';
      });

      # The four pure libraries as another Lean project uses them: examples/consumer requires
      # them by path, then builds and runs. Only the toolchain is here, with no native library
      # and none of ffiEnvironment.
      consumer = pkgs.stdenv.mkDerivation {
        pname = "lean-cyberkrill-consumer";
        version = releaseVersion;
        src = pkgs.lib.fileset.toSource {
          root = ./.;
          fileset = pkgs.lib.fileset.unions [
            ./lean-toolchain ./examples/consumer ./packages/sha256 ./packages/bitcoin
            ./packages/lightning ./packages/fedimint-invite
          ];
        };
        nativeBuildInputs = [ lean ];
        dontConfigure = true;
        buildPhase = ''
          export HOME=$TMPDIR
          cd examples/consumer
          lake build
          lake exe consumer
        '';
        installPhase = "touch $out";
      };

      # The Local suite: the built binary against a throwaway regtest Bitcoin Core node. The
      # build sandbox gives it loopback and no other network.
      augurServer = import ./nix/augur-server.nix { inherit pkgs; src = augur-src; };
      localSuite =
        assert recordingPkgs.bitcoind.version == "31.1";
        pkgs.runCommand "cyberkrill-local-suite" {
          nativeBuildInputs = [ recordingPkgs.bitcoind pkgs.coreutils pkgs.curl pkgs.util-linux augurServer ];
          CYBERKRILL_BIN = "${cyberkrill}/bin/cyberkrill";
        } ''
          export HOME=$TMPDIR
          ${cyberkrill.suites}/bin/cyberkrill-local-suite
          touch $out
        '';

      # The Live suite reaches public services, so no check runs it: `nix run .#live-suite`. Its
      # DCA report reads a throwaway regtest node, hence bitcoind. It tests the flake's binary
      # unless CYBERKRILL_BIN names another one, such as the static release's.
      liveSuite = pkgs.writeShellScriptBin "cyberkrill-live-suite" ''
        export PATH=${recordingPkgs.bitcoind}/bin:${pkgs.coreutils}/bin:$PATH
        export CYBERKRILL_BIN=''${CYBERKRILL_BIN:-${cyberkrill}/bin/cyberkrill}
        export SSL_CERT_FILE=${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt
        exec ${cyberkrill.suites}/bin/cyberkrill-live-suite "$@"
      '';

      # The VM suite boots the official cloud images of Alpine, Debian, Ubuntu and Fedora under
      # KVM and runs a static binary in each, without Nix and with the distribution's own CA
      # bundle. It needs /dev/kvm, the internet and an image cache, so no check runs it:
      # `nix run .#vm-suite -- --cache "$CACHE_DIR" result/bin/cyberkrill` after
      # `nix build .#cyberkrill-static`. Its tools come from this nixpkgs and nowhere else on
      # PATH. See scripts/vm-suite/run.sh; the image pins are in scripts/vm-suite/images.txt.
      vmSuiteFiles = pkgs.lib.fileset.toSource {
        root = ./scripts/vm-suite;
        fileset = ./scripts/vm-suite;
      };
      vmSuite = pkgs.writeShellScriptBin "cyberkrill-vm-suite" ''
        export PATH=${pkgs.lib.makeBinPath (with pkgs; [
          qemu_kvm cloud-utils cdrkit curl coreutils gnugrep gnused util-linux procps python3
        ])}
        export CYBERKRILL_VM_SUITE_DIR=${vmSuiteFiles}
        exec ${pkgs.bash}/bin/bash ${vmSuiteFiles}/run.sh "$@"
      '';

      # Lean v4.37.1 built from source against musl, for the static v1 release. A package only:
      # it is in no check, so `nix flake check` does not build it. See nix/musl/lean-musl.nix.
      # Use GMP's upstream xz archive for both the static link and the release bundle.
      gmpStatic = pkgs.pkgsStatic.gmp.overrideAttrs (old: {
        src = pkgs.fetchurl {
          url = "mirror://gnu/gmp/gmp-${old.version}.tar.xz";
          hash = "sha256-o8K4AgG4nmhhb0rTC8Zq7kknw85Q4zkpyoGdXENTiJg=";
        };
      });
      leanMusl = import ./nix/musl/lean-musl.nix { inherit pkgs gmpStatic; };

      # The app linked statically with that toolchain, for the v1 release. A package only, like
      # lean-musl: no check depends on it. See nix/musl/cyberkrill-static.nix.
      cyberkrillStatic = import ./nix/musl/cyberkrill-static.nix {
        inherit pkgs leanMusl lean4-cli;
        lckNative = lckNativeStatic;
        src = appSource;
        version = releaseVersion;
      };

      releaseBundle = import ./nix/release-bundle.nix {
        inherit pkgs cyberkrillStatic gmpStatic leanMusl lean4-cli;
        cargoDeps = lckNativeStatic.cargoDeps;
      };
    in
    {
      packages.${system} = {
        default = cyberkrill;
        live-suite = liveSuite;
        vm-suite = vmSuite;
        inherit lean;
        lck-native = lckNative;
        lck-native-static = lckNativeStatic;
        lck-http = lckNative;
        lck-http-static = lckNativeStatic;
        lean-musl = leanMusl;
        cyberkrill-static = cyberkrillStatic;
        release-bundle = releaseBundle;
      };

      apps.${system} = {
        live-suite = {
          type = "app";
          program = "${liveSuite}/bin/cyberkrill-live-suite";
          meta.description = "End-to-end tests of cyberkrill against public services";
        };
        vm-suite = {
          type = "app";
          program = "${vmSuite}/bin/cyberkrill-vm-suite";
          meta.description = "The static cyberkrill binary in Alpine, Debian, Ubuntu and Fedora VMs under KVM";
        };
      };

      checks.${system} = {
        default = cyberkrill;
        local = localSuite;
        inherit consumer;
        # The release installs every licence file of this tree that the notices name for the binary into
        # its bundle under its own name, one `install` line for each.
        release-licences = pkgs.runCommand "release-licences" { } ''
          sed '/^## 3[.]/,$d' ${./THIRD-PARTY-NOTICES.md} |
            grep -o 'packages/[^` ]*/LICENSE-[A-Za-z0-9-]*' | sort -u > named
          sed -nE 's|^ *install -D?m644 [$][{][.][.]/([^}]*/([^}/]*))[}] "[$]third_party/([^".]*/)?\2"$|\1|p' \
            ${./nix/release-bundle.nix} | sort -u > installed
          comm -23 named installed > missing
          [ -s named ] && [ ! -s missing ] ||
            { echo "named in THIRD-PARTY-NOTICES.md, but not in the release:" >&2; cat missing >&2; exit 1; }
          mv named "$out"
        '';
        cyberkrill-sh = pkgs.runCommand "cyberkrill-sh-tests" {
          nativeBuildInputs = [ pkgs.jq pkgs.python3 pkgs.util-linux ];
        } ''
          mkdir -p scripts
          cp ${./cyberkrill.sh} cyberkrill.sh
          cp ${./scripts/test-cyberkrill-sh.sh} scripts/test-cyberkrill-sh.sh
          bash scripts/test-cyberkrill-sh.sh
          touch "$out"
        '';
      };

      devShells.${system} = {
        recordings =
          assert recordingPkgs.bitcoind.version == "31.1";
          assert recordingPkgs.python3Packages.bip32.version == "5.0";
          assert recordingPkgs.python3Packages.mnemonic.version == "0.21";
          recordingPkgs.mkShell {
            packages = [
              (recordingPkgs.python3.withPackages (ps: [ ps.bip32 ps.mnemonic ]))
              recordingPkgs.bitcoind recordingPkgs.curl recordingPkgs.iproute2
              recordingPkgs.util-linux recordingPkgs.coreutils recordingPkgs.gnugrep
              recordingPkgs.glibc.bin recordingPkgs.glibc.getent
            ];
          };
        default = pkgs.mkShell (ffiEnvironment // {
          shellHook = ''
            _cli_root=$(git rev-parse --show-toplevel)
            if [ ! -d "$_cli_root/packages/cyberkrill/.lake/packages/Cli" ]; then
              mkdir -p "$_cli_root/packages/cyberkrill/.lake/packages"
              cp -r ${lean4-cli} "$_cli_root/packages/cyberkrill/.lake/packages/Cli"
              chmod -R u+w "$_cli_root/packages/cyberkrill/.lake/packages/Cli"
            fi
          '';
          packages = [
            lean pkgs.glibc.bin pkgs.binutils pkgs.python3 pkgs.openssl pkgs.util-linux pkgs.iproute2
            pkgs.gitMinimal pkgs.which
          ];
        });
        # The shell of the musl toolchain probe, nix/musl/build-lean-musl.sh. The sandboxed build
        # is `nix build .#lean-musl`.
        musl = import ./nix/musl/musl-shell.nix { inherit pkgs; };
      };
    };
}
