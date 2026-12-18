#!/bin/bash
# encrypt_archive.sh — создание и проверка 7z-архива
# Формат: 7z, шифрование AES-256 (по умолчанию), заголовки зашифрованы (-mhe=on)
# Требуется: 7-Zip (проверено на 7-Zip 23.01 x64)
#
# Распаковка (7z запросит пароль):
#   7z x /путь/к/архиву.7z
# Можно распаковать в нужный каталог и/или передать пароль сразу:
#   7z x -o/куда/распаковать /путь/к/архиву.7z
#   7z x -p'пароль' /путь/к/архиву.7z

set -euo pipefail

# --- Проверка зависимости ---
if ! command -v 7z >/dev/null 2>&1; then
    echo "Ошибка: 7z не найден. Установите: sudo apt install 7zip" >&2
    exit 1
fi

echo "=== Создание квантово-устойчивого 7z-архива (AES-256, заголовки зашифрованы) ==="

# --- 1. Пароль ---
while true; do
    IFS= read -rsp "Пароль (рекомендуется 20+ символов): " password; echo
    IFS= read -rsp "Повторите пароль: " password2; echo

    [[ -z "$password" ]] && { echo "Пароль не может быть пустым." >&2; continue; }
    [[ "$password" != "$password2" ]] && { echo "Пароли не совпадают. Попробуйте снова." >&2; continue; }

    if [[ ${#password} -lt 12 ]]; then
        echo "⚠  ПРЕДУПРЕЖДЕНИЕ: пароль короче 12 символов — небезопасно для долгосрочного хранения." >&2
        read -rp "Продолжить всё равно? [y/N]: " ans
        [[ "$ans" =~ ^[Yy]$ ]] || continue
    fi
    break
done

# --- 2. Директория-источник ---
read -rp "Директория для архивации: " src_dir
src_dir="${src_dir/#\~/$HOME}"
[[ ! -d "$src_dir" ]] && { echo "Ошибка: директория не найдена: $src_dir" >&2; exit 1; }
src_dir_abs=$(cd "$src_dir" && pwd)
parent=$(dirname "$src_dir_abs")
name=$(basename "$src_dir_abs")

# --- 3. Путь для архива ---
read -rp "Путь для архива (например, ~/backup.7z): " out_arc
out_arc="${out_arc/#\~/$HOME}"

# Автоматически добавить .7z, если пользователь не указал расширение
if [[ "$out_arc" != *.7z ]]; then
    echo "    ℹ  Расширение не указано — добавляю .7z: ${out_arc}.7z"
    out_arc="${out_arc}.7z"
fi

if [[ -e "$out_arc" ]]; then
    read -rp "Файл $out_arc существует. Перезаписать? [y/N]: " ans
    [[ "$ans" =~ ^[Yy]$ ]] || { echo "Отмена."; exit 0; }
    rm -f "$out_arc"
fi
mkdir -p "$(dirname "$out_arc")"
out_dir_abs=$(cd "$(dirname "$out_arc")" && pwd)
out_arc_abs="$out_dir_abs/$(basename "$out_arc")"

# --- Временные файлы и очистка ---
tmp_log=$(mktemp)
tmp_list=$(mktemp)
trap 'rm -f "$tmp_log" "$tmp_list"; unset password password2' EXIT

# --- 4. Создание архива (7z + AES-256 по умолчанию + зашифрованные заголовки) ---
echo
echo "==> Создание архива (7z, AES-256, заголовки зашифрованы)..."
# ВАЖНО: параметр -mem=AES256 убран — для 7z он не нужен и вызывает E_INVALIDARG
if ! ( cd "$parent" && printf '%s\n' "$password" | 7z a -t7z -p -mhe=on -y "$out_arc_abs" "./$name" ) > "$tmp_log" 2>&1; then
    echo "ОШИБКА при создании архива:" >&2
    cat "$tmp_log" >&2
    exit 1
fi
ls -lh "$out_arc_abs"

# --- 5. Проверка целостности и пароля (7z t) ---
# Потоковая проверка: читает и расшифровывает блоки по очереди, на диск ничего не пишет.
echo
echo "==> Проверка целостности и пароля (7z t)..."
if ! printf '%s\n' "$password" | 7z t -t7z "$out_arc_abs" > "$tmp_log" 2>&1; then
    echo "ОШИБКА: архив повреждён или пароль неверен." >&2
    cat "$tmp_log" >&2
    exit 1
fi
echo "    ✓ OK: архив целостен, пароль корректен."

# --- 6. Проверка шифрования: заголовки зашифрованы, все данные — 7zAES ---
echo
echo "==> Проверка шифрования (AES-256, заголовки зашифрованы)..."

# 6a. Без пароля заголовки читаться не должны (иначе -mhe=on не сработал).
# -p'' гарантирует немедленную ошибку вместо запроса пароля.
if 7z l -slt -p'' "$out_arc_abs" </dev/null >/dev/null 2>&1; then
    echo "    ⚠  ОШИБКА: заголовки архива читаются без пароля — шифрование заголовков не работает!" >&2
    exit 2
fi

# 6b. Читаем список с паролем и проверяем метод каждой непустой записи.
if ! printf '%s\n' "$password" | 7z l -slt "$out_arc_abs" > "$tmp_list" 2>/dev/null; then
    echo "    ⚠  Не удалось прочитать заголовки архива с паролем." >&2
    exit 2
fi

methods=$(grep '^Method = ' "$tmp_list" | sort -u || true)
if [[ -z "$methods" ]]; then
    echo "    ⚠  Не удалось получить список методов шифрования." >&2
    exit 2
fi
echo "$methods" | sed 's/^/      /'

if ! awk -F ' = ' '
function check() {
    if (has_size && size + 0 > 0) {
        total++
        if (enc != "+" || method !~ /7zAES/) {
            printf "Непустая запись не зашифрована 7zAES: %s (Encrypted=%s, Method=%s)\n", path, enc, method > "/dev/stderr"
            bad = 1
        }
    }
    path = ""; size = ""; enc = ""; method = ""; has_size = 0
}
/^$/ { check(); next }
$1 == "Path" { path = substr($0, index($0, " = ") + 3) }
$1 == "Size" { size = substr($0, index($0, " = ") + 3); has_size = 1 }
$1 == "Encrypted" { enc = substr($0, index($0, " = ") + 3) }
$1 == "Method" { method = substr($0, index($0, " = ") + 3) }
END {
    check()
    if (bad) exit 1
    printf "      Проверено непустых файлов: %d\n", total
}
' "$tmp_list"; then
    echo "    ⚠  AES-256 (7zAES) НЕ подтверждён для всех данных!" >&2
    exit 2
fi

if ! echo "$methods" | grep -q "7zAES"; then
    echo "    ⚠  AES-256 (7zAES) НЕ обнаружен в архиве!" >&2
    exit 2
fi
echo "    ✓ OK: заголовки зашифрованы, данные используют AES-256 (7zAES)."

# --- 7. Итог ---
echo
echo "============================================"
echo "ГОТОВО ✅"
echo "Архив:      $out_arc_abs"
echo "Размер:     $(du -h "$out_arc_abs" | cut -f1)"
echo "Формат:     7z"
echo "Шифрование: AES-256 (по умолчанию), заголовки зашифрованы (-mhe=on)"
echo "Проверки:   целостность ✓  шифрование ✓"
echo "Распаковка: 7z x \"$out_arc_abs\""
echo "============================================"
