import re

file_path = "DipperLarecMP.lua"
map_path = "map.md"

with open(file_path, "r", encoding="utf-8", errors="ignore") as f:
    lines = f.readlines()

total_lines = len(lines)
chunk_size = 200

with open(map_path, "w", encoding="utf-8") as f:
    f.write("# Карта файла DipperLarecMP.lua\n\n")

func_pattern = re.compile(r'^\s*(?:local\s+)?function\s+([a-zA-Z0-9_\.:]+)\s*\(|^\s*([a-zA-Z0-9_\.:]+)\s*=\s*function\s*\(')

for start in range(1, total_lines + 1, chunk_size):
    end = min(start + chunk_size - 1, total_lines)
    chunk_lines = lines[start - 1:end]
    
    chunk_functions = []
    for idx, line in enumerate(chunk_lines):
        abs_line = start + idx
        match = func_pattern.search(line)
        if match:
            fname = match.group(1) or match.group(2)
            desc = "Функция"
            for p_idx in range(idx - 1, max(-1, idx - 4), -1):
                p_line = chunk_lines[p_idx].strip()
                if p_line.startswith("--"):
                    desc = p_line.lstrip("- ").strip()
                    break
                elif p_line == "":
                    continue
                else:
                    break
            chunk_functions.append((abs_line, fname, desc))
            
    with open(map_path, "a", encoding="utf-8") as f:
        f.write(f"## Кусок {start}-{end}\n")
        f.write("| Строка | Функция | Описание |\n")
        f.write("|---|---|---|\n")
        if chunk_functions:
            for line_no, fname, desc in chunk_functions:
                f.write(f"| {line_no} | `{fname}` | {desc} |\n")
        else:
            f.write("| - | *Нет функций* | - |\n")
        f.write("\n")
    print(f"Обработан кусок {start}-{end}, найдено функций: {len(chunk_functions)}")
