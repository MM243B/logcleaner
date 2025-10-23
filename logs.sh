#!/bin/bash

# Скрипт для управления дисковым пространством
# Использование: ./cleanup_logs.sh <путь_к_папке> [порог_%] [путь_к_backup]

set -euo pipefail

# Цвета для вывода
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

# Функция для вывода ошибок
error() {
    echo -e "${RED}[ERROR]${NC} $1" >&2
    exit 1
}

# Функция для вывода информации
info() {
    echo -e "${GREEN}[INFO]${NC} $1"
}

# Функция для вывода предупреждений
warn() {
    echo -e "${YELLOW}[WARN]${NC} $1"
}

# Проверка аргументов
if [ $# -lt 1 ]; then
    error "Использование: $0 <путь_к_папке> [порог_%] [путь_к_backup]"
fi

LOG_DIR="$1"
THRESHOLD="${2:-70}"
BACKUP_DIR="${3:-$(dirname "$LOG_DIR")/backup}"

# Валидация аргументов
if [ ! -d "$LOG_DIR" ]; then
    error "Директория '$LOG_DIR' не существует"
fi

if ! [[ "$THRESHOLD" =~ ^[0-9]+$ ]] || [ "$THRESHOLD" -lt 0 ] || [ "$THRESHOLD" -gt 100 ]; then
    error "Порог должен быть числом от 0 до 100"
fi

# Создание директории backup если не существует
mkdir -p "$BACKUP_DIR"

info "Проверка использования диска для: $LOG_DIR"
info "Порог заполнения: $THRESHOLD%"
info "Директория backup: $BACKUP_DIR"

# Получение процента использования файловой системы
USAGE=$(df -P "$LOG_DIR" | awk 'NR==2 {print $5}' | sed 's/%//')

info "Текущее использование диска: $USAGE%"

# Проверка порога
if [ "$USAGE" -le "$THRESHOLD" ]; then
    info "Использование диска ($USAGE%) ниже порога ($THRESHOLD%). Очистка не требуется."
    exit 0
fi

warn "Использование диска ($USAGE%) превышает порог ($THRESHOLD%). Начинаю архивацию..."

# Получение информации о файловой системе
FS_BLOCKS=$(df -P "$LOG_DIR" | awk 'NR==2 {print $2}')
FS_USED=$(df -P "$LOG_DIR" | awk 'NR==2 {print $3}')

# Вычисление целевого использования (на 5% ниже порога для запаса)
TARGET_PERCENT=$((THRESHOLD - 5))
TARGET_USED=$((FS_BLOCKS * TARGET_PERCENT / 100))
NEED_TO_FREE=$((FS_USED - TARGET_USED))

info "Необходимо освободить: $((NEED_TO_FREE / 1024)) MB"

# Поиск файлов в LOG_DIR (не рекурсивно, только обычные файлы)
# Сортировка по времени модификации (старые первыми)
mapfile -t OLD_FILES < <(find "$LOG_DIR" -maxdepth 1 -type f -printf '%T@ %s %p\n' | sort -n | awk '{print $3}')

if [ ${#OLD_FILES[@]} -eq 0 ]; then
    warn "В директории '$LOG_DIR' нет файлов для архивации"
    exit 0
fi

info "Найдено файлов: ${#OLD_FILES[@]}"

# Вычисление сколько файлов нужно удалить
FREED_SPACE=0
FILES_TO_ARCHIVE=()

for file in "${OLD_FILES[@]}"; do
    if [ ! -f "$file" ]; then
        continue
    fi

    FILE_SIZE=$(stat -c%s "$file" 2>/dev/null || echo 0)
    FILES_TO_ARCHIVE+=("$file")
    FREED_SPACE=$((FREED_SPACE + FILE_SIZE / 1024)) # в KB

    # Проверяем достаточно ли освободили места
    NEW_USAGE=$((FS_USED - FREED_SPACE))
    NEW_PERCENT=$((NEW_USAGE * 100 / FS_BLOCKS))

    if [ "$NEW_PERCENT" -le "$TARGET_PERCENT" ]; then
        break
    fi
done

if [ ${#FILES_TO_ARCHIVE[@]} -eq 0 ]; then
    warn "Нет файлов для архивации"
    exit 0
fi

info "Будет заархивировано файлов: ${#FILES_TO_ARCHIVE[@]}"
info "Ожидаемое освобождение места: $((FREED_SPACE / 1024)) MB"

# Создание архива
TIMESTAMP=$(date +%Y%m%d_%H%M%S)
ARCHIVE_NAME="archive_${TIMESTAMP}.tar.gz"
ARCHIVE_PATH="$BACKUP_DIR/$ARCHIVE_NAME"

info "Создание архива: $ARCHIVE_NAME"

# Создание временного файла со списком файлов
TMP_LIST=$(mktemp)
trap 'rm -f "$TMP_LIST"' EXIT

printf '%s\n' "${FILES_TO_ARCHIVE[@]}" > "$TMP_LIST"

# Архивация файлов
if tar -czf "$ARCHIVE_PATH" -T "$TMP_LIST" 2>/dev/null; then
    info "Архив создан: $ARCHIVE_PATH"

    # Проверка целостности архива
    if tar -tzf "$ARCHIVE_PATH" >/dev/null 2>&1; then
        info "Архив проверен, целостность OK"

        # Удаление заархивированных файлов
        DELETED_COUNT=0
        while IFS= read -r file; do
            if rm -f "$file" 2>/dev/null; then
                ((DELETED_COUNT++))
            else
                warn "Не удалось удалить: $file"
            fi
        done < "$TMP_LIST"

        info "Удалено файлов: $DELETED_COUNT"

        # Проверка нового использования диска
        NEW_USAGE=$(df -P "$LOG_DIR" | awk 'NR==2 {print $5}' | sed 's/%//')
        info "Новое использование диска: $NEW_USAGE%"

        if [ "$NEW_USAGE" -le "$THRESHOLD" ]; then
            info "Очистка завершена успешно"
        else
            warn "Использование всё ещё выше порога, может потребоваться ещё одна итерация"
        fi
    else
        error "Архив повреждён, файлы не будут удалены"
    fi
else
    error "Не удалось создать архив"
fi

exit 0
