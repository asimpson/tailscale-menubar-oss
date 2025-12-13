{ pkgs ? import <nixpkgs> {} }:

pkgs.mkShell {
  buildInputs = [
    pkgs.nodejs_22
  ];

  shellHook = ''
    DIRECTORY_NAME="/tmp/$(basename "$PWD")"
    mkdir -p $DIRECTORY_NAME/npm
    export NODE_PATH=$DIRECTORY_NAME/npm
    export NPM_CONFIG_PREFIX=$NODE_PATH
    export PATH=$PATH:$NODE_PATH/bin
  '';
}
