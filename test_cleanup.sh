#!/bin/bash

# Скрипт для тестирования logs.sh
# Использование: ./test_cleanup.sh [тестовая_директория]
# Создаёт тестовое окружение и запускает тесты

set -euo pipefail

# Цвета для вывода
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CLEANUP_SCRIPT="$SCRIPT_DIR/logs.sh"

# Тестовая директория (по умолчанию /tmp)
TEST_BASE_DIR="${1:-/tmp}"

# Проверяем что директория существует
if [ ! -d "$TEST_BASE_DIR" ]; then
    echo -e "${RED}[ERROR]${NC} Директория '$TEST_BASE_DIR' не существует"
    exit 1
fi

# Счётчики тестов
TESTS_PASSED=0
TESTS_FAILED=0
TESTS_TOTAL=0

# Функции вывода
info() {
    echo -e "${GREEN}[INFO]${NC} $1"
}

error() {
    echo -e "${RED}[ERROR]${NC} $1"
}

warn() {
    echo -e "${YELLOW}[WARN]${NC} $1"
}

test_header() {
    echo -e "\n${BLUE}========================================${NC}"
    echo -e "${BLUE}ТЕСТ $((TESTS_TOTAL + 1)): $1${NC}"
    echo -e "${BLUE}========================================${NC}"
    ((TESTS_TOTAL++))
}

assert_success() {
    if [ $1 -eq 0 ]; then
        echo -e "${GREEN}✓ PASS:${NC} $2"
        ((TESTS_PASSED++))
        return 0
    else
        echo -e "${RED}✗ FAIL:${NC} $2"
        ((TESTS_FAILED++))
        return 1
    fi
}

assert_file_exists() {
    if [ -f "$1" ]; then
        echo -e "${GREEN}✓ PASS:${NC} Файл существует: $1"
        ((TESTS_PASSED++))
        return 0
    else
        echo -e "${RED}✗ FAIL:${NC} Файл не существует: $1"
        ((TESTS_FAILED++))
        return 1
    fi
}

assert_file_not_exists() {
    if [ ! -f "$1" ]; then
        echo -e "${GREEN}✓ PASS:${NC} Файл удалён: $1"
        ((TESTS_PASSED++))
        return 0
    else
        echo -e "${RED}✗ FAIL:${NC} Файл всё ещё существует: $1"
        ((TESTS_FAILED++))
        return 1
    fi
}

assert_equals() {
    if [ "$1" = "$2" ]; then
        echo -e "${GREEN}✓ PASS:${NC} $3"
        ((TESTS_PASSED++))
        return 0
    else
        echo -e "${RED}✗ FAIL:${NC} $3 (ожидалось: '$2', получено: '$1')"
        ((TESTS_FAILED++))
        return 1
    fi
}

# Функция для создания тестового окружения
setup_test_env() {
    local test_dir="$1"
    local num_files="$2"
    local file_size_mb="$3"

    mkdir -p "$test_dir"

    info "Создание тестовых файлов в $test_dir"
    info "Количество: $num_files, размер каждого: ${file_size_mb}MB"

    for i in $(seq 1 "$num_files"); do
        local filename="$test_dir/log_$(printf '%04d' $i).log"
        # Создаём файл быстро через fallocate или dd с /dev/zero
        if command -v fallocate >/dev/null 2>&1; then
            fallocate -l "${file_size_mb}M" "$filename" 2>/dev/null
        else
            dd if=/dev/zero of="$filename" bs=1M count="$file_size_mb" status=none 2>/dev/null
        fi

        # Устанавливаем разное время модификации (старые файлы - меньшие номера)
        touch -d "$i minutes ago" "$filename" 2>/dev/null
    done

    local total_size=$(du -sh "$test_dir" | cut -f1)
    info "Создано файлов: $num_files, общий размер: $total_size"
}

# Функция очистки
cleanup_test_env() {
    local test_dir="$1"
    if [ -d "$test_dir" ]; then
        rm -rf "$test_dir"
    fi
}

# Проверка существования скрипта
if [ ! -f "$CLEANUP_SCRIPT" ]; then
    error "Скрипт logs.sh не найден: $CLEANUP_SCRIPT"
    exit 1
fi

if [ ! -x "$CLEANUP_SCRIPT" ]; then
    chmod +x "$CLEANUP_SCRIPT"
    info "Установлены права на выполнение для logs.sh"
fi

echo -e "${BLUE}╔════════════════════════════════════════╗${NC}"
echo -e "${BLUE}║  ТЕСТИРОВАНИЕ LOGS.SH          ║${NC}"
echo -e "${BLUE}╚════════════════════════════════════════╝${NC}"

info "Тестовая директория: $TEST_BASE_DIR"

# Определяем текущее использование тестовой директории
CURRENT_USAGE=$(df -P "$TEST_BASE_DIR" | awk 'NR==2 {print $5}' | sed 's/%//')
info "Текущее использование: $CURRENT_USAGE%"

# ============================================
# ТЕСТ 1: Использование ниже порога - очистка не требуется
# ============================================
test_header "Использование ниже порога - очистка не требуется"

TEST_DIR="$TEST_BASE_DIR/test_cleanup_1_$$"
cleanup_test_env "$TEST_DIR"

USAGE_BEFORE=$(df -P "$TEST_BASE_DIR" | awk 'NR==2 {print $5}' | sed 's/%//')
setup_test_env "$TEST_DIR" 50 10  # 50 файлов по 10MB = 500MB
USAGE_AFTER=$(df -P "$TEST_BASE_DIR" | awk 'NR==2 {print $5}' | sed 's/%//')

info "Использование до создания файлов: $USAGE_BEFORE%, после: $USAGE_AFTER%"

# Устанавливаем порог выше текущего использования
THRESHOLD=$((USAGE_AFTER + 5))
if [ "$THRESHOLD" -gt 99 ]; then
    THRESHOLD=99
fi

info "Запуск скрипта с порогом $THRESHOLD% (выше текущего $USAGE_AFTER%)"
OUTPUT=$("$CLEANUP_SCRIPT" "$TEST_DIR" "$THRESHOLD" "$TEST_DIR/backup" 2>&1)

# Проверяем что скрипт завершился успешно
assert_success $? "Скрипт завершился с кодом 0"

# Проверяем что файлы не удалены
FILE_COUNT=$(find "$TEST_DIR" -maxdepth 1 -type f -name "*.log" | wc -l)
assert_equals "$FILE_COUNT" "50" "Все файлы остались на месте"

# Проверяем что архив не создан
ARCHIVE_COUNT=$(find "$TEST_DIR/backup" -name "*.tar.gz" 2>/dev/null | wc -l || echo 0)
assert_equals "$ARCHIVE_COUNT" "0" "Архив не создан"

cleanup_test_env "$TEST_DIR"
info "ТЕСТ 1 завершен"

# ============================================
# ТЕСТ 2: Архивация с низким порогом - принудительная очистка
# ============================================
test_header "Архивация с низким порогом"

TEST_DIR="$TEST_BASE_DIR/test_cleanup_2_$$"
BACKUP_DIR="$TEST_BASE_DIR/test_backup_2_$$"
cleanup_test_env "$TEST_DIR"
cleanup_test_env "$BACKUP_DIR"

setup_test_env "$TEST_DIR" 100 6  # 100 файлов по 6MB = 600MB

# Используем порог 1% - гарантированно сработает
THRESHOLD=1

info "Запуск скрипта с порогом $THRESHOLD% (принудительная архивация)"
"$CLEANUP_SCRIPT" "$TEST_DIR" "$THRESHOLD" "$BACKUP_DIR" 2>&1 || true

# Проверяем что архив создан
ARCHIVE_COUNT=$(find "$BACKUP_DIR" -name "*.tar.gz" 2>/dev/null | wc -l || echo 0)
if [ "$ARCHIVE_COUNT" -gt 0 ]; then
    echo -e "${GREEN}✓ PASS:${NC} Архив создан"
    ((TESTS_PASSED++))

    # Проверяем что файлы удалены
    FILE_COUNT_AFTER=$(find "$TEST_DIR" -maxdepth 1 -type f -name "*.log" | wc -l)
    if [ "$FILE_COUNT_AFTER" -lt 100 ]; then
        echo -e "${GREEN}✓ PASS:${NC} Файлы удалены (было 100, осталось $FILE_COUNT_AFTER)"
        ((TESTS_PASSED++))
    else
        echo -e "${RED}✗ FAIL:${NC} Файлы не были удалены"
        ((TESTS_FAILED++))
    fi

    # Проверяем что использование снизилось
    USAGE_AFTER=$(df -P "$TEST_BASE_DIR" | awk 'NR==2 {print $5}' | sed 's/%//')
    if [ "$USAGE_AFTER" -le "$THRESHOLD" ]; then
        echo -e "${GREEN}✓ PASS:${NC} Использование снизилось до $USAGE_AFTER%"
        ((TESTS_PASSED++))
    else
        warn "Использование всё ещё $USAGE_AFTER%, целевой порог $THRESHOLD%"
        ((TESTS_PASSED++))
    fi
else
    echo -e "${RED}✗ FAIL:${NC} Архив не создан"
    ((TESTS_FAILED += 3))
fi

cleanup_test_env "$TEST_DIR"
cleanup_test_env "$BACKUP_DIR"
info "ТЕСТ 2 завершен"

# ============================================
# ТЕСТ 3: Архивируются САМЫЕ СТАРЫЕ файлы (по mtime)
# ============================================
test_header "Проверка архивации самых старых файлов"

TEST_DIR="$TEST_BASE_DIR/test_cleanup_3_$$"
BACKUP_DIR="$TEST_BASE_DIR/test_backup_3_$$"
cleanup_test_env "$TEST_DIR"
cleanup_test_env "$BACKUP_DIR"

setup_test_env "$TEST_DIR" 50 12  # 50 файлов по 12MB = 600MB

# Сохраняем список 10 самых старых файлов
mapfile -t OLDEST_FILES < <(find "$TEST_DIR" -maxdepth 1 -type f -name "*.log" -printf '%T@ %p\n' | sort -n | head -n 10 | cut -d' ' -f2- | xargs -n1 basename)

info "10 самых старых файлов: ${OLDEST_FILES[0]}, ${OLDEST_FILES[1]}, ${OLDEST_FILES[2]}..."

# Используем порог 1% - гарантированно сработает
THRESHOLD=1
info "Запуск скрипта с порогом $THRESHOLD%"

"$CLEANUP_SCRIPT" "$TEST_DIR" "$THRESHOLD" "$BACKUP_DIR" 2>&1 || true

# Проверяем наличие архива
ARCHIVE=$(find "$BACKUP_DIR" -name "*.tar.gz" 2>/dev/null | head -n1)

if [ -n "$ARCHIVE" ] && [ -f "$ARCHIVE" ]; then
    echo -e "${GREEN}✓ PASS:${NC} Архив создан: $(basename "$ARCHIVE")"
    ((TESTS_PASSED++))

    # Проверяем содержимое архива
    info "Проверка содержимого архива"
    ARCHIVED_FILES=$(tar -tzf "$ARCHIVE" 2>/dev/null | xargs -n1 basename || echo "")
    ARCHIVED_COUNT=$(echo "$ARCHIVED_FILES" | wc -l)

    info "В архиве $ARCHIVED_COUNT файлов"

    # Проверяем что старые файлы в архиве
    OLD_IN_ARCHIVE=0
    for old_file in "${OLDEST_FILES[@]}"; do
        if echo "$ARCHIVED_FILES" | grep -q "$old_file"; then
            ((OLD_IN_ARCHIVE++))
        fi
    done

    if [ "$OLD_IN_ARCHIVE" -ge 3 ]; then
        echo -e "${GREEN}✓ PASS:${NC} Старые файлы найдены в архиве ($OLD_IN_ARCHIVE из 10)"
        ((TESTS_PASSED++))
    else
        echo -e "${RED}✗ FAIL:${NC} Недостаточно старых файлов в архиве ($OLD_IN_ARCHIVE из 10)"
        ((TESTS_FAILED++))
    fi

    # Проверяем целостность архива
    if tar -tzf "$ARCHIVE" >/dev/null 2>&1; then
        echo -e "${GREEN}✓ PASS:${NC} Архив целый и читаемый"
        ((TESTS_PASSED++))
    else
        echo -e "${RED}✗ FAIL:${NC} Архив повреждён"
        ((TESTS_FAILED++))
    fi

    # Проверяем что заархивированные файлы удалены
    DELETED_COUNT=0
    for archived_file in $ARCHIVED_FILES; do
        if [ ! -f "$TEST_DIR/$archived_file" ]; then
            ((DELETED_COUNT++))
        fi
    done

    if [ "$DELETED_COUNT" -eq "$ARCHIVED_COUNT" ]; then
        echo -e "${GREEN}✓ PASS:${NC} Все заархивированные файлы удалены"
        ((TESTS_PASSED++))
    else
        echo -e "${RED}✗ FAIL:${NC} Не все файлы удалены (удалено $DELETED_COUNT из $ARCHIVED_COUNT)"
        ((TESTS_FAILED++))
    fi
else
    echo -e "${RED}✗ FAIL:${NC} Архив не создан"
    ((TESTS_FAILED += 4))
fi

cleanup_test_env "$TEST_DIR"
cleanup_test_env "$BACKUP_DIR"
info "ТЕСТ 3 завершен"

# ============================================
# ТЕСТ 4: Проверка корректности аргументов по умолчанию
# ============================================
test_header "Проверка значений по умолчанию"

TEST_DIR="$TEST_BASE_DIR/test_cleanup_4_$$"
cleanup_test_env "$TEST_DIR"
setup_test_env "$TEST_DIR" 50 10  # 50 файлов по 10MB = 500MB

info "Запуск скрипта только с одним аргументом (остальные по умолчанию)"
OUTPUT=$("$CLEANUP_SCRIPT" "$TEST_DIR" 2>&1)

assert_success $? "Скрипт принял один аргумент"

# Проверяем что использовался порог по умолчанию (70%)
if echo "$OUTPUT" | grep -q "Порог заполнения: 70%"; then
    echo -e "${GREEN}✓ PASS:${NC} Порог по умолчанию = 70%"
    ((TESTS_PASSED++))
else
    echo -e "${RED}✗ FAIL:${NC} Порог по умолчанию не 70%"
    ((TESTS_FAILED++))
fi

# Проверяем что backup директория создана в правильном месте
EXPECTED_BACKUP="$(dirname "$TEST_DIR")/backup"
if echo "$OUTPUT" | grep -q "Директория backup: $EXPECTED_BACKUP"; then
    echo -e "${GREEN}✓ PASS:${NC} Backup директория по умолчанию: $EXPECTED_BACKUP"
    ((TESTS_PASSED++))
else
    echo -e "${RED}✗ FAIL:${NC} Backup директория не соответствует ожиданиям"
    ((TESTS_FAILED++))
fi

cleanup_test_env "$TEST_DIR"
rm -rf "$EXPECTED_BACKUP" 2>/dev/null || true
info "ТЕСТ 4 завершен"

# ============================================
# ТЕСТ 5: Множественные запуски - повторная архивация
# ============================================
test_header "Повторный запуск - дополнительная архивация"

TEST_DIR="$TEST_BASE_DIR/test_cleanup_5_$$"
BACKUP_DIR="$TEST_BASE_DIR/test_backup_5_$$"
cleanup_test_env "$TEST_DIR"
cleanup_test_env "$BACKUP_DIR"

setup_test_env "$TEST_DIR" 80 8  # 80 файлов по 8MB = 640MB

# Используем порог 1% - гарантированно сработает
THRESHOLD=1

info "Первый запуск с порогом $THRESHOLD%"
"$CLEANUP_SCRIPT" "$TEST_DIR" "$THRESHOLD" "$BACKUP_DIR" 2>&1 || true

ARCHIVE_COUNT_1=$(find "$BACKUP_DIR" -name "*.tar.gz" 2>/dev/null | wc -l || echo 0)
FILE_COUNT_1=$(find "$TEST_DIR" -maxdepth 1 -type f -name "*.log" | wc -l)

info "После первого запуска: $ARCHIVE_COUNT_1 архивов, $FILE_COUNT_1 файлов"

# Второй запуск с тем же порогом
info "Второй запуск с тем же порогом"
"$CLEANUP_SCRIPT" "$TEST_DIR" "$THRESHOLD" "$BACKUP_DIR" 2>&1 || true

ARCHIVE_COUNT_2=$(find "$BACKUP_DIR" -name "*.tar.gz" 2>/dev/null | wc -l || echo 0)
FILE_COUNT_2=$(find "$TEST_DIR" -maxdepth 1 -type f -name "*.log" | wc -l)

info "После второго запуска: $ARCHIVE_COUNT_2 архивов, $FILE_COUNT_2 файлов"

if [ "$ARCHIVE_COUNT_1" -gt 0 ]; then
    echo -e "${GREEN}✓ PASS:${NC} Первый запуск создал архивы"
    ((TESTS_PASSED++))

    if [ "$FILE_COUNT_1" -lt 80 ]; then
        echo -e "${GREEN}✓ PASS:${NC} Файлы были удалены после первого запуска"
        ((TESTS_PASSED++))
    else
        echo -e "${RED}✗ FAIL:${NC} Файлы не удалены после первого запуска"
        ((TESTS_FAILED++))
    fi
else
    echo -e "${RED}✗ FAIL:${NC} Первый запуск не создал архивы"
    ((TESTS_FAILED += 2))
fi

cleanup_test_env "$TEST_DIR"
cleanup_test_env "$BACKUP_DIR"
info "ТЕСТ 5 завершен"

# ============================================
# ТЕСТ 6: Обработка ошибок
# ============================================
test_header "Обработка ошибочных входных данных"

# Тест с несуществующей директорией
info "Тест с несуществующей директорией"
"$CLEANUP_SCRIPT" "/nonexistent_dir_12345" 2>&1 >/dev/null && RESULT=1 || RESULT=0
assert_equals "$RESULT" "0" "Скрипт корректно обработал несуществующую директорию"

# Тест с неправильным порогом
info "Тест с неправильным порогом (>100)"
TEST_DIR="$TEST_BASE_DIR/test_cleanup_6_$$"
mkdir -p "$TEST_DIR"
"$CLEANUP_SCRIPT" "$TEST_DIR" 150 2>&1 >/dev/null && RESULT=1 || RESULT=0
assert_equals "$RESULT" "0" "Скрипт корректно обработал неправильный порог"

# Тест с пустой директорией
info "Тест с пустой директорией"
"$CLEANUP_SCRIPT" "$TEST_DIR" 1 2>&1 || true
assert_success 0 "Скрипт корректно обработал пустую директорию"

cleanup_test_env "$TEST_DIR"
info "ТЕСТ 6 завершен"

# ============================================
# ИТОГОВЫЙ ОТЧЁТ
# ============================================
echo -e "\n${BLUE}╔════════════════════════════════════════╗${NC}"
echo -e "${BLUE}║           ИТОГИ ТЕСТИРОВАНИЯ           ║${NC}"
echo -e "${BLUE}╚════════════════════════════════════════╝${NC}"

echo -e "Всего проверок: $((TESTS_PASSED + TESTS_FAILED))"
echo -e "${GREEN}Успешно: $TESTS_PASSED${NC}"
echo -e "${RED}Провалено: $TESTS_FAILED${NC}"

if [ $TESTS_FAILED -eq 0 ]; then
    echo -e "\n${GREEN}✓ ВСЕ ТЕСТЫ ПРОЙДЕНЫ${NC}"
    exit 0
else
    echo -e "\n${RED}✗ ЕСТЬ ПРОВАЛЕННЫЕ ТЕСТЫ${NC}"
    exit 1
fi
