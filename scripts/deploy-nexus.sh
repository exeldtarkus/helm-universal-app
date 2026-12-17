#!/bin/bash

set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(dirname "$SCRIPT_DIR")"

BUILD_DIR="$ROOT_DIR/build"
DEPLOY_DIR="$SCRIPT_DIR/deploy"

M2_DEFAULT="$HOME/.m2/settings.xml"

mkdir -p "$BUILD_DIR"
mkdir -p "$DEPLOY_DIR"

clear
echo "===================================================="
echo "        HELM CHART BUILD & NEXUS DEPLOYMENT         "
echo "===================================================="

# ------------------------------------------------------------------
# STEP 1 - Load Nexus Config
# ------------------------------------------------------------------

echo "[1/7] Loading Nexus configuration..."

DEPLOY_M2_FILE="$DEPLOY_DIR/settings.xml"

# Jika settings.xml sudah ada di deploy folder
if [ -f "$DEPLOY_M2_FILE" ]; then

    echo "[OK] Using cached settings.xml from deploy folder"
    M2_PATH="$DEPLOY_M2_FILE"

else

    echo "[INFO] settings.xml not found in deploy folder"

    read -p "Enter path to Maven settings.xml [Default: ~/.m2/settings.xml]: " USER_M2

    M2_PATH=${USER_M2:-$M2_DEFAULT}

    if [ ! -f "$M2_PATH" ]; then
        echo "[ERROR] settings.xml not found!"
        exit 1
    fi

    echo "[INFO] Copying settings.xml to deploy directory..."

    cp "$M2_PATH" "$DEPLOY_M2_FILE"

    M2_PATH="$DEPLOY_M2_FILE"

fi

echo "[OK] settings.xml ready"

# Ambil field <username>/<password>/<url> dari blok <id>$1</id> di settings.xml
xml_field() {
    grep -A 5 "<id>$1</id>" "$M2_PATH" | grep "<$2>" | head -n 1 | sed "s/.*<$2>\(.*\)<\/$2>.*/\1/" | xargs
}

# URL lama diambil dari mirror <id>nexus</id> (hanya scheme://host:port)
OLD_NEXUS_URL=$(xml_field nexus url | sed -E 's#^(https?://[^/]+).*#\1#')

# Target upload: "<server-id settings.xml>|<base url>|<nama repo helm>"
TARGETS=(
    "nexus|$OLD_NEXUS_URL|helm-repositories"
    "nexus-bcalife|${BCALIFE_NEXUS_URL:-http://10.3.1.67:8081}|${BCALIFE_HELM_REPO:-helm-repositories}"
)

echo ""
echo "Pilih target Nexus:"
for i in "${!TARGETS[@]}"; do
    IFS='|' read -r T_ID T_URL T_REPO <<< "${TARGETS[$i]}"
    echo "$((i + 1))) $T_ID  ->  $T_URL/repository/$T_REPO/"
done
echo "a) Semua target"
read -p "Select target [1-${#TARGETS[@]}/a] (Default: 1): " TARGET_OPTION
TARGET_OPTION=${TARGET_OPTION:-1}

if [ "$TARGET_OPTION" = "a" ]; then
    SELECTED=("${TARGETS[@]}")
elif [[ $TARGET_OPTION =~ ^[0-9]+$ ]] && [ "$TARGET_OPTION" -ge 1 ] && [ "$TARGET_OPTION" -le "${#TARGETS[@]}" ]; then
    SELECTED=("${TARGETS[$((TARGET_OPTION - 1))]}")
else
    echo "[ERROR] Invalid target"
    exit 1
fi

# Validasi URL + kredensial semua target SEBELUM Chart.yaml diubah
declare -A T_USER T_PASS
for T in "${SELECTED[@]}"; do
    IFS='|' read -r T_ID T_URL T_REPO <<< "$T"
    if [[ ! $T_URL =~ ^https?://[^/]+$ ]]; then
        echo "[ERROR] Nexus URL untuk '$T_ID' tidak valid: '$T_URL'"
        exit 1
    fi
    T_USER[$T_ID]=$(xml_field "$T_ID" username)
    T_PASS[$T_ID]=$(xml_field "$T_ID" password)
    if [ -z "${T_USER[$T_ID]}" ]; then
        echo "[INFO] <server><id>$T_ID</id> tidak ada di settings.xml"
        read -p "Username $T_ID: " "T_USER[$T_ID]"
        read -s -p "Password $T_ID: " "T_PASS[$T_ID]"; echo ""
    fi
    # Cek login + repo ada (200) sebelum lanjut
    CODE=$(curl -sk -o /dev/null -w "%{http_code}" -u "${T_USER[$T_ID]}:${T_PASS[$T_ID]}" "$T_URL/service/rest/v1/repositories/helm/hosted/$T_REPO")
    if [ "$CODE" != "200" ]; then
        echo "[ERROR] $T_ID: cek repo '$T_REPO' gagal (HTTP $CODE). 401 = user/password salah, 404 = repo belum dibuat"
        exit 1
    fi
    echo "[OK] $T_ID: $T_URL/repository/$T_REPO/"
done

# ------------------------------------------------------------------
# STEP 2 - Read Chart.yaml
# ------------------------------------------------------------------

echo ""
echo "[2/6] Reading Chart.yaml..."

CHART_FILE="$ROOT_DIR/Chart.yaml"

if [ ! -f "$CHART_FILE" ]; then
    echo "[ERROR] Chart.yaml not found!"
    exit 1
fi

CHART_NAME=$(grep "^name:" "$CHART_FILE" | awk '{print $2}')
CURRENT_VERSION=$(grep "^version:" "$CHART_FILE" | awk '{print $2}')

if [ -z "$CURRENT_VERSION" ]; then
    echo "[ERROR] Version not found in Chart.yaml"
    exit 1
fi

echo "[OK] Chart Name    : $CHART_NAME"
echo "[OK] Current Ver   : $CURRENT_VERSION"

# ------------------------------------------------------------------
# STEP 3 - Choose Version Increment
# ------------------------------------------------------------------

echo ""
echo "[3/6] Choose version increment type"
echo "------------------------------------"
echo "1) MAJOR  (X.0.0)"
echo "2) MINOR  (X.Y.0)"
echo "3) PATCH  (X.Y.Z)"
echo "4) CURRENT ($CURRENT_VERSION) - deploy ulang versi sekarang tanpa bump, mis. baru ter-upload di salah satu Nexus"
echo ""

read -p "Select option [1-4] (Default: 3): " VERSION_OPTION
VERSION_OPTION=${VERSION_OPTION:-3}

IFS='.' read -r MAJOR MINOR PATCH <<< "$CURRENT_VERSION"

case $VERSION_OPTION in

1)
    MAJOR=$((MAJOR + 1))
    MINOR=0
    PATCH=0
    INCREMENT_TYPE="MAJOR"
    ;;

2)
    MINOR=$((MINOR + 1))
    PATCH=0
    INCREMENT_TYPE="MINOR"
    ;;

3)
    PATCH=$((PATCH + 1))
    INCREMENT_TYPE="PATCH"
    ;;

4)
    INCREMENT_TYPE="CURRENT"
    ;;

*)
    echo "[ERROR] Invalid option"
    exit 1
    ;;
esac

NEW_VERSION="$MAJOR.$MINOR.$PATCH"

echo "[OK] Increment Type : $INCREMENT_TYPE"
echo "[OK] New Version    : $NEW_VERSION"

# ------------------------------------------------------------------
# STEP 4 - Update Chart.yaml
# ------------------------------------------------------------------

echo ""
echo "[4/6] Updating Chart.yaml..."

if [ "$INCREMENT_TYPE" = "CURRENT" ]; then
    echo "[SKIP] Versi tidak diubah"
else
    sed -i "s/version: $CURRENT_VERSION/version: $NEW_VERSION/" "$CHART_FILE"
    echo "[OK] Chart.yaml updated"
fi

# ------------------------------------------------------------------
# STEP 5 - Helm Package
# ------------------------------------------------------------------

echo ""
echo "[5/6] Packaging Helm chart..."

EXISTING_PACKAGE="$BUILD_DIR/$CHART_NAME-$NEW_VERSION.tgz"

# Mode CURRENT: pakai .tgz yang dulu sudah di-upload supaya isi chart di semua Nexus sama persis
if [ "$INCREMENT_TYPE" = "CURRENT" ] && [ -f "$EXISTING_PACKAGE" ]; then
    PACKAGE_NAME=$(basename "$EXISTING_PACKAGE")
    echo "[INFO] Pakai package yang sudah ada (tidak di-package ulang)"
else
    if [ "$INCREMENT_TYPE" = "CURRENT" ]; then
        echo "[WARN] $EXISTING_PACKAGE tidak ada, package ulang dari source sekarang (isi bisa beda dari yang sudah di-upload)"
    fi
    PACKAGE_OUTPUT=$(helm package "$ROOT_DIR" --destination "$BUILD_DIR")
    PACKAGE_FILE=$(echo "$PACKAGE_OUTPUT" | awk '{print $NF}')
    PACKAGE_NAME=$(basename "$PACKAGE_FILE")
fi

echo "[OK] Package created:"
echo "     $PACKAGE_NAME"

# ------------------------------------------------------------------
# STEP 6 - Upload to Nexus
# ------------------------------------------------------------------

echo ""
echo "[6/6] Uploading chart to Nexus..."

UPLOAD_URLS=""
for T in "${SELECTED[@]}"; do
    IFS='|' read -r T_ID T_URL T_REPO <<< "$T"
    UPLOAD_URL="$T_URL/repository/$T_REPO/"
    echo "[INFO] Upload ke $T_ID ($UPLOAD_URL)"
    # --fail: HTTP >= 400 (401, 400 versi sudah ada, dll) menghentikan script sebelum git commit
    if ! curl -sk --fail-with-body -u "${T_USER[$T_ID]}:${T_PASS[$T_ID]}" \
         --upload-file "$BUILD_DIR/$PACKAGE_NAME" \
         "$UPLOAD_URL"; then
        # Mode CURRENT: target yang sudah punya versi ini (400) dilewati, target lain tetap di-upload
        if [ "$INCREMENT_TYPE" = "CURRENT" ]; then
            echo "[WARN] Upload ke $T_ID gagal (versi $NEW_VERSION kemungkinan sudah ada), lanjut target berikutnya"
            continue
        fi
        echo "[ERROR] Upload ke $T_ID gagal"
        exit 1
    fi
    echo "[OK] Upload ke $T_ID successful"
    UPLOAD_URLS="$UPLOAD_URLS $UPLOAD_URL"
done

# ------------------------------------------------------------------
# STEP 7 - Git Commit & Push
# ------------------------------------------------------------------

echo ""
echo "[7/7] Updating Git repository..."

cd "$ROOT_DIR"

# Check if git repo exists
if [ "$INCREMENT_TYPE" = "CURRENT" ]; then
    echo "[SKIP] Versi tidak berubah, tidak ada yang di-commit"
elif [ ! -d ".git" ]; then
    echo "[WARN] Not a git repository. Skipping git commit."
else

    git add Chart.yaml

    git commit -m "deploy - new version ${NEW_VERSION}" || echo "[INFO] Nothing to commit"

    echo "[INFO] Pushing changes to remote..."

    git push

    echo "[OK] Git repository updated"
fi

# ------------------------------------------------------------------
# FINISH
# ------------------------------------------------------------------

echo ""
echo "===================================================="
echo "           HELM CHART DEPLOYMENT SUCCESS            "
echo "===================================================="
echo ""
echo "Chart        : $CHART_NAME"
echo "Version      : $NEW_VERSION"
echo "Package File : $BUILD_DIR/$PACKAGE_NAME"
echo "Repository   :$UPLOAD_URLS"
echo "===================================================="
echo ""