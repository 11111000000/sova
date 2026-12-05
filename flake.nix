{
  description = "Sova — планировщик ритма работы с AI";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/b6018f87da91d19d0ab4cf979885689b469cdd41";
  };

  outputs = { self, nixpkgs }:
    let
      systems = [ "x86_64-linux" ];
      forAllSystems = f:
        nixpkgs.lib.genAttrs systems (system: f nixpkgs.legacyPackages.${system});
    in
    {
      devShells = forAllSystems (pkgs:
        let
          o = pkgs.ocamlPackages;
          lib = pkgs.lib;

          direct = [
            o.yojson
            o.cmdliner
            o.lwt
            o.dream
            o.alcotest
          ];

          isOcaml = pkg: pkg ? name && lib.hasPrefix "ocaml" pkg.name;
          depsOf = pkg:
            lib.filter isOcaml
              ((pkg.propagatedBuildInputs or []) ++ (pkg.buildInputs or []));
          closure = seen: pkgs:
            lib.foldl'
              (acc: pkg:
                if lib.elem pkg seen then acc
                else
                  let seen' = seen ++ [ pkg ]; in
                  acc ++ [ pkg ] ++ closure seen' (depsOf pkg))
              [] pkgs;
          siteLib = pkg: "${pkg}/lib/ocaml/${o.ocaml.version}/site-lib";
          ocamlPath = lib.concatStringsSep ":"
            ([ "${o.ocaml}/lib/ocaml" ]
            ++ lib.unique (lib.map siteLib (closure [] direct)));
        in
        {
          default = pkgs.mkShell {
            name = "sova-dev";
            packages = [
              o.ocaml
              o.dune_3
              o.findlib
              pkgs.curl
              pkgs.nodejs_22
            ] ++ direct;
            shellHook = ''
              export OCAMLPATH="${ocamlPath}"
              export PATH="${o.ocaml}/bin:${o.dune_3}/bin:$PATH"
              echo "sova dev shell" >&2
            '';
          };
        });

      packages = forAllSystems (pkgs:
        let
          o = pkgs.ocamlPackages;
        in
        {
          sova = o.buildDunePackage {
            pname = "sova";
            version = "0.1.0";
            src = ./backend;
            nativeBuildInputs = [ o.dune_3 ];
            buildInputs = [
              o.yojson
              o.cmdliner
              o.lwt
              o.dream
              o.alcotest
            ];
            # Контрактный тест с fake Doska требует python3, curl и loopback —
            # этого нет в build-sandbox Nix. Здесь гоняем все unit-тесты;
            # полный runtest остаётся devshell-гейтом (nix develop -c dune runtest).
            checkPhase = ''
              runHook preCheck
              dune build @install
              dune exec test/domain_test.exe
              dune exec test/ledger_test.exe
              dune exec test/doska_client_test.exe
              runHook postCheck
            '';
            doCheck = true;
            meta = {
              description = "Планировщик ритма работы с AI";
              mainProgram = "sova";
              platforms = [ "x86_64-linux" ];
              license = nixpkgs.lib.licenses.mit;
            };
          };
        });

      checks = forAllSystems (pkgs: {
        package = self.packages.${pkgs.system}.sova;
      });
    };
}
