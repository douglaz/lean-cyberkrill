# Copyright (c) 2026 lean-cyberkrill developers. Released under the MIT License or the
# Apache License 2.0, at your option; see LICENSE-MIT and LICENSE-APACHE.
#
# The Lean v4.37.1 toolchain built from source against musl, for the static v1 release
# (plan.md section 3, "Static musl release task"). `nix build .#lean-musl` builds it; it is
# a package and not a check, so `nix flake check` never builds it.
#
# This is nix/musl/build-lean-musl.sh as a sandboxed derivation. What it adds to that probe:
#
# - Everything Lean's CMake downloads is a fixed-output fetch, put where CMake looks for it
#   (see the root CMakeLists.txt of the pinned source):
#   - mimalloc v3.4.5, through FetchContent's FETCHCONTENT_SOURCE_DIR_MIMALLOC;
#   - cadical rel-3.0.1, built here with Lean's own src/cadical.mk and handed over as
#     -DCADICAL (the program), -DCADICAL_LIB (the library Lean links) and -DCADICAL_INCLUDE_DIR;
#   - leantar v0.1.22-pre2, the upstream static musl binary, unpacked where CMake would unpack it.
# - One change to the Lean source (`postPatch`): the link flags Lean bakes into `leanc` and
#   Lake name GMP, libuv and OpenSSL as `-l` flags instead of the `.so` paths CMake found, so
#   the same flags resolve to static archives in a static link.
# - Two C compiler wrappers in `bin/`. `musl-cc` links dynamically against musl and is the
#   default `LEAN_CC` of `lake` and `leanc`, so neither falls back to a glibc `cc` on PATH.
#   `musl-static-cc` is the `LEAN_CC` for static executables: its link line starts with
#   `-static` and ends in `-Wl,-Bstatic`. It links executables only, not shared libraries.
# - Two things the probe did without: -DLEAN_PLATFORM_TARGET (CMake asks the compiler for the
#   triple with a clang-only option, and gcc leaves it empty), and an install step, whose make
#   needs the stdenv's SHELL. git stays among the build tools, as in the probe's shell: CMake
#   will not configure Lean's optional checker targets without one, though it clones nothing.
#
# The heavy build (`unwrapped`) and the wrappers are two derivations, so a change to a wrapper
# or to the checks beside it does not rebuild Lean.
#
# The toolchain's own programs are dynamically linked against musl. Nothing here comes from
# the official glibc release of Lean.
{ pkgs, gmpStatic }:
let
  inherit (pkgs) lib;
  p = pkgs.pkgsMusl;
  s = pkgs.pkgsStatic // { gmp = gmpStatic; };
  cc = p.stdenv.cc;

  version = "4.37.1";

  # Tag v4.37.1.
  leanSrc = pkgs.fetchFromGitHub {
    owner = "leanprover";
    repo = "lean4";
    rev = "6be762c4573d467cf3159beda61a8e74cc269a36";
    hash = "sha256-hQrGbXoGd6/j2taKTGeY3XQ+clK5YFHYPHoQhDgBZms=";
  };
  # Tag v3.4.5, the GIT_TAG of FetchContent_Declare(mimalloc).
  mimallocSrc = pkgs.fetchFromGitHub {
    owner = "microsoft";
    repo = "mimalloc";
    rev = "acf2fdd329f9dc2a7ffe3f12a133fe7175e39378";
    hash = "sha256-vNVZw2YsDkf0GcdFTNb/fXMQLQYvoc8P425LupPShpo=";
  };
  # Tag rel-3.0.1, the GIT_TAG of ExternalProject_Add(cadical).
  cadicalSrc = pkgs.fetchFromGitHub {
    owner = "arminbiere";
    repo = "cadical";
    rev = "c60730422e758ef1cebe7aeddf2dda31c996bf04";
    hash = "sha256-oHebG9VBtEnxmBpfP6A/f/UNIx2AXbLPs0NHPoNlZfY=";
  };
  # LEANTAR_VERSION v0.1.22-pre2, the archive CMake's file(DOWNLOAD) asks for on x86_64 Linux.
  leantarName = "leantar-v0.1.22-pre2-x86_64-unknown-linux-musl";
  leantarArchive = pkgs.fetchurl {
    url = "https://github.com/Kha/leangz/releases/download/v0.1.22-pre2/${leantarName}.tar.gz";
    hash = "sha256-AawcZCY68ztSwwEKqnEcNGwaXnMbBGaTJlSUb1ZKtg0=";
  };

  # The libraries the baked link flags name: shared ones for the toolchain itself and for
  # dynamic links, static archives for static links.
  libDirs = pkgSet: map (l: "${lib.getLib l}/lib") [ pkgSet.gmp pkgSet.libuv pkgSet.openssl ];
  linkDirFlags = pkgSet: lib.concatMapStringsSep " " (d: "-L${d}") (libDirs pkgSet);

  unwrapped = p.stdenv.mkDerivation {
    pname = "lean4-musl-unwrapped";
    inherit version;
    src = leanSrc;

    # The inputs of nix/musl/musl-shell.nix, less perl. git clones nothing: CMake refuses to
    # configure the optional checker targets, which nothing here builds, unless it finds one.
    nativeBuildInputs = [ pkgs.cmake pkgs.gitMinimal p.buildPackages.pkg-config ];
    buildInputs = [ p.gmp p.libuv p.openssl ];
    hardeningDisable = [ "all" ];
    enableParallelBuilding = true;
    dontUseCmakeConfigure = true;

    # The only change to the Lean source. CMake appends the libraries it found to
    # LEAN_EXTRA_LINKER_FLAGS as full `.so` paths, and that string is compiled into the
    # toolchain as the flags `leanc` and Lake link every program with. A `.so` path cannot be
    # linked statically; `-lgmp -luv -lssl -lcrypto` can, against whichever archives `-L` finds.
    postPatch = ''
      substituteInPlace src/CMakeLists.txt \
        --replace-fail 'string(APPEND LEAN_EXTRA_LINKER_FLAGS " ''${GMP_LIBRARIES}")' \
                       'string(APPEND LEAN_EXTRA_LINKER_FLAGS " -lgmp")' \
        --replace-fail 'string(APPEND LEAN_EXTRA_LINKER_FLAGS " ''${LIBUV_LDFLAGS}")' \
                       'string(APPEND LEAN_EXTRA_LINKER_FLAGS " -luv")' \
        --replace-fail 'string(APPEND LEAN_EXTRA_LINKER_FLAGS " ''${OPENSSL_LIBRARIES_STR}")' \
                       'string(APPEND LEAN_EXTRA_LINKER_FLAGS " -lssl -lcrypto")'
      patchShebangs stage0/src/bin src/bin script
    '';

    configurePhase = ''
      runHook preConfigure
      export HOME=$TMPDIR
      # Lake and lean start one thread per core unless told otherwise; keep to the cores nix allows.
      export LEAN_NUM_THREADS=$NIX_BUILD_CORES
      mkdir -p build/release
      cd build/release

      # The three downloads, at the paths the root CMakeLists.txt uses.
      mkdir -p mimalloc/src cadical/src leantar
      cp -r --no-preserve=mode ${mimallocSrc} mimalloc/src/mimalloc
      cp -r --no-preserve=mode ${cadicalSrc} cadical/src/cadical
      tar -xzf ${leantarArchive} -C leantar
      test -x leantar/${leantarName}/leantar

      # cadical, as ExternalProject_Add(cadical) builds it: src/cadical.mk inside the cadical
      # source, which writes ../../cadical and ../../libcadical.a. The library goes into Lean's own
      # shared libraries: position-independent, and not exported from them.
      make -C cadical/src/cadical -f "$PWD/../../src/cadical.mk" -j"$NIX_BUILD_CORES" \
        CXX=c++ AR=ar CXXFLAGS="-DNCLOSEFROM -fPIC -fvisibility=hidden"

      # LEAN_PLATFORM_TARGET: CMake asks the compiler with a clang-only option, and gcc leaves
      # the triple that `lean --version` and Lake report empty.
      cmake ../.. \
        -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX="$out" \
        -DUSE_GITHASH=OFF -DSTRIP_BINARIES=OFF -DINSTALL_LICENSE=OFF \
        -DLEAN_PLATFORM_TARGET=${p.stdenv.hostPlatform.config} \
        -DFETCHCONTENT_SOURCE_DIR_MIMALLOC="$PWD/mimalloc/src/mimalloc" \
        -DCADICAL="$PWD/cadical/cadical" \
        -DCADICAL_LIB="$PWD/cadical/libcadical.a" \
        -DCADICAL_INCLUDE_DIR="$PWD/cadical/src/cadical/src"
      runHook postConfigure
    '';

    # The root `install` target would run the stage builds again first. SHELL as the build
    # phase passes it: make's own default shell is not in the sandbox.
    installPhase = ''
      runHook preInstall
      make -C stage1 SHELL="$SHELL" install
      runHook postInstall
    '';

    meta = {
      description = "Lean ${version} built from source against musl, without compiler wrappers";
      homepage = "https://lean-lang.org";
      license = lib.licenses.asl20;
      platforms = [ "x86_64-linux" ];
    };
  };
in
pkgs.runCommand "lean4-musl-${version}"
  {
    inherit version;
    nativeBuildInputs = [ pkgs.file pkgs.binutils pkgs.patchelf ];
    # No glibc anywhere in what the toolchain needs at run time.
    disallowedRequisites = [ pkgs.stdenv.cc.libc ];
    passthru = {
      inherit unwrapped mimallocSrc cadicalSrc;
      staticLibDirs = libDirs s;
    };
    meta = unwrapped.meta // {
      description = "Lean ${version} built from source against musl, with a LEAN_CC wrapper for static executables";
    };
  }
  ''
    # The unwrapped toolchain, with `lake` and `leanc` replaced by wrappers. Lean and Lake
    # find their files from the real path of the program, so the links are enough.
    mkdir -p $out/bin
    for entry in ${unwrapped}/*; do
      [ "$(basename "$entry")" = bin ] || ln -s "$entry" $out/
    done
    for program in ${unwrapped}/bin/*; do
      ln -s "$program" $out/bin/
    done
    rm $out/bin/lake $out/bin/leanc

    # Lake resolves its sysroot through the unwrapped binary, so pass LEAN_AR explicitly
    # (defaulting to $out/bin/llvm-ar, which points to musl binutils ar) alongside LEAN_CC.
    ln -s ${cc}/bin/ar $out/bin/llvm-ar

    cat > $out/bin/musl-cc <<EOF
    #!${p.runtimeShell}
    # The musl C compiler, with the shared GMP, libuv and OpenSSL the Lean runtime links.
    exec ${cc}/bin/cc ${linkDirFlags p} "\$@"
    EOF

    cat > $out/bin/musl-static-cc <<EOF
    #!${p.runtimeShell}
    # LEAN_CC for static executables: the musl C compiler with the static GMP, libuv and
    # OpenSSL the Lean runtime links. The trailing -Wl,-Bstatic keeps the libraries the
    # compiler adds after the arguments (libgcc, libc) static whatever the arguments switched to.
    exec ${cc}/bin/cc -static ${linkDirFlags s} "\$@" -Wl,-Bstatic
    EOF

    for program in lake leanc; do
      cat > $out/bin/$program <<EOF
    #!${p.runtimeShell}
    LEAN_CC="\''${LEAN_CC:-$out/bin/musl-cc}" LEAN_AR="\''${LEAN_AR:-$out/bin/llvm-ar}" exec ${unwrapped}/bin/$program "\$@"
    EOF
    done
    chmod +x $out/bin/musl-cc $out/bin/musl-static-cc $out/bin/lake $out/bin/leanc

    # The link flags compiled into the toolchain name the three libraries with -l, not by path.
    flags=$($out/bin/leanc --print-ldflags)
    echo "leanc --print-ldflags: $flags"
    case " $flags " in
      *" -lgmp -luv -lssl -lcrypto "*) ;;
      *) echo "the link flags lack -lgmp -luv -lssl -lcrypto" >&2; exit 1 ;;
    esac
    case "$flags" in
      *.so*) echo "the link flags name a .so" >&2; exit 1 ;;
    esac

    # Every dynamically linked program in the toolchain loads through musl.
    find -L ${unwrapped}/bin ${unwrapped}/lib -type f | while read -r elf; do
      if interpreter=$(patchelf --print-interpreter "$elf" 2>/dev/null); then
        case "$interpreter" in
          */ld-musl-x86_64.so.1) ;;
          *) echo "$elf loads through $interpreter, not musl" >&2; exit 1 ;;
        esac
      fi
    done

    # A hello program and static archive, built through the musl wrappers.
    export HOME=$TMPDIR
    export LEAN_NUM_THREADS=$NIX_BUILD_CORES
    mkdir hello
    cd hello
    echo 'def greeting : String := "hello from lean-musl"' > Hello.lean
    printf 'import Hello\ndef main : IO Unit := IO.println greeting\n' > Main.lean
    printf 'name = "hello"\n\n[[lean_lib]]\nname = "Hello"\n\n[[lean_exe]]\nname = "hello"\nroot = "Main"\n' > lakefile.toml
    runs() {
      local out
      out=$("$1") || { echo "$1 failed" >&2; exit 1; }
      [ "$out" = "hello from lean-musl" ] || { echo "$1 printed the wrong text" >&2; exit 1; }
    }
    static() {
      local file_out headers
      file_out=$(file "$1") || { echo "file failed on $1" >&2; exit 1; }
      printf '%s\n' "$file_out" | grep -q 'statically linked' || { printf '%s\n' "$file_out" >&2; exit 1; }
      headers=$(readelf -lW "$1") || { echo "readelf failed on $1" >&2; exit 1; }
      if printf '%s\n' "$headers" | grep -Eq 'INTERP|DYNAMIC'; then
        echo "$1 has a dynamic section or an interpreter" >&2; exit 1
      fi
      runs "$1"
    }

    # 0. Wrapped lake points LEAN_AR at bin/llvm-ar and archives a static library with no ar on PATH.
    lake_ar=$($out/bin/lake env printenv LEAN_AR) || { echo "lake env printenv LEAN_AR failed" >&2; exit 1; }
    [ "$lake_ar" = "$out/bin/llvm-ar" ] || { echo "unexpected LEAN_AR: $lake_ar" >&2; exit 1; }
    (
      PATH="$out/bin:${pkgs.coreutils}/bin"
      if command -v ar >/dev/null 2>&1; then
        echo "unexpected ar on minimal PATH" >&2; exit 1
      fi
      LEAN_CC=$out/bin/musl-static-cc $out/bin/lake build Hello:static
    )
    [ -f .lake/build/lib/libhello_Hello.a ] || { echo "missing libhello_Hello.a" >&2; exit 1; }
    ar_info=$(file .lake/build/lib/libhello_Hello.a) || { echo "file failed on libhello_Hello.a" >&2; exit 1; }
    printf '%s\n' "$ar_info" | grep -q 'current ar archive' || { printf '%s\n' "$ar_info" >&2; exit 1; }

    # 1. Lake with the static LEAN_CC.
    LEAN_CC=$out/bin/musl-static-cc $out/bin/lake build hello
    static .lake/build/bin/hello

    # 2. Standalone lean and leanc with the static LEAN_CC.
    echo 'def main : IO Unit := IO.println "hello from lean-musl"' > Solo.lean
    $out/bin/lean -c Solo.c Solo.lean
    LEAN_CC=$out/bin/musl-static-cc $out/bin/leanc Solo.c -o hello-leanc
    static ./hello-leanc

    # 3. Lake with its default LEAN_CC: dynamic, and loaded through musl.
    rm -rf .lake
    $out/bin/lake build hello
    case "$(patchelf --print-interpreter .lake/build/bin/hello)" in
      */ld-musl-x86_64.so.1) ;;
      *) echo "the default link does not load through musl" >&2; exit 1 ;;
    esac
    runs .lake/build/bin/hello
  ''
