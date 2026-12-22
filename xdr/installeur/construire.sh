#!/usr/bin/env bash
# Construit les fichiers à télécharger de Sentinelle XDR :
#   Sentinelle-XDR-<version>.zip         le dossier « xdr » (INSTALLER.cmd)
#   Sentinelle-XDR-Setup-<version>.exe   l'installateur (NSIS 3, cible 64 bits)
#   SHA256SUMS.txt                       leurs empreintes
#
# Usage : installeur/construire.sh DOSSIER_DE_SORTIE [ADRESSE_DU_SERVEUR]
#   ADRESSE_DU_SERVEUR : adresse proposée d'office aux postes de consultation (vide par défaut).
#
# Seuls les fichiers suivis par git sont embarqués : jamais config.php, installeur.php ni data/.
# Prérequis (Debian, Ubuntu) : apt-get install nsis zip
set -euo pipefail

racine=$(cd "$(dirname "$0")/.." && pwd)
sortie=${1:?Indiquez le dossier de sortie}
serveur=${2:-}
mkdir -p "$sortie"
sortie=$(cd "$sortie" && pwd)
version=$(sed -n "s/^const XDR_VERSION = '\([0-9.]*\)';.*/\1/p" "$racine/app/bootstrap.php")
[[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "Version introuvable dans app/bootstrap.php" >&2; exit 1; }

travail=$(mktemp -d)
trap 'rm -rf "$travail"' EXIT
mkdir -p "$travail/xdr"
git -C "$racine" ls-files -z -- . ':!installeur' ':!.gitattributes' ':!.gitignore' |
    tar -C "$racine" --null -T - -cf - | tar -C "$travail/xdr" -xf -

exe="$sortie/Sentinelle-XDR-Setup-$version.exe"
zip="$sortie/Sentinelle-XDR-$version.zip"
rm -f "$exe" "$zip"
(cd "$travail" && zip -q -X -r "$zip" xdr)
makensis -V2 -INPUTCHARSET UTF8 "-DVERSION=$version" "-DPAQUET=$travail/xdr" "-DSORTIE=$exe" "-DSERVEUR_DEFAUT=$serveur" \
    "$racine/installeur/Sentinelle-XDR.nsi"
(cd "$sortie" && sha256sum "$(basename "$exe")" "$(basename "$zip")" | tee SHA256SUMS.txt)
