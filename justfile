# kpi-thesis: клас, шаблони й перевірки для диплома та курсових КПІ ФІОТ (кафедра ІПІ).
ROOT := replace(justfile_directory(), '\', '/')
# MacTeX puts its binaries here; GUI-launched shells don't always have it on PATH.
export PATH := if path_exists('/Library/TeX/texbin') == "true" { '/Library/TeX/texbin:' + env('PATH') } else { env('PATH') }

[private]
default:
    @just --list

# Зробити клас видимим для TeX (у TEXMFHOME: ~/Library/texmf на macOS, ~/texmf деінде)
install:
    #!/usr/bin/env bash
    set -euo pipefail
    texmf=$(kpsewhich -var-value TEXMFHOME)
    dest="$texmf/tex/latex/kpi-thesis"
    mkdir -p "$texmf/tex/latex"
    case "$(uname -s)" in
      MINGW*|MSYS*|CYGWIN*)
        # Git Bash's ln -s copies; a junction needs no admin rights and follows git pull.
        # rmdir drops a junction without touching its target.
        [ -e "$dest" ] && { cmd //c rmdir "$(cygpath -w "$dest")" 2>/dev/null || rm -rf "$dest"; }
        if ! cmd //c mklink //J "$(cygpath -w "$dest")" "$(cygpath -w "{{ROOT}}/tex")" >/dev/null; then
          cp -R "{{ROOT}}/tex" "$dest"
          echo "{{ROOT}}" > "$dest/.repo"
          echo "junction failed, class copied: rerun 'just install' after every git pull"
        fi ;;
      *)
        rm -rf "$dest"
        ln -s "{{ROOT}}/tex" "$dest" ;;
    esac
    kpsewhich kpi-thesis.cls

# Прибрати клас з TEXMFHOME
uninstall:
    #!/usr/bin/env bash
    dest="$(kpsewhich -var-value TEXMFHOME)/tex/latex/kpi-thesis"
    case "$(uname -s)" in
      MINGW*|MSYS*|CYGWIN*) cmd //c rmdir "$(cygpath -w "$dest")" 2>/dev/null || rm -rf "$dest" ;;
      *) rm -rf "$dest" ;;
    esac

# Скіл без плагіна: симлінк у ~/.claude/skills (не разом із плагіном)
install-skill:
    mkdir -p "$HOME/.claude/skills"
    ln -sfn "{{ROOT}}/skills/kpi-thesis" "$HOME/.claude/skills/kpi-thesis"

# Скіл для OpenCode без install-skill (OpenCode читає й ~/.claude/skills): симлінк у ~/.config/opencode/skills
install-opencode-skill:
    mkdir -p "${XDG_CONFIG_HOME:-$HOME/.config}/opencode/skills"
    ln -sfn "{{ROOT}}/skills/kpi-thesis" "${XDG_CONFIG_HOME:-$HOME/.config}/opencode/skills/kpi-thesis"

# Нова робота з шаблону: just new diploma ~/kpi/diploma
[no-cd]
new kind dir:
    test -d "{{ROOT}}/templates/{{kind}}" || { echo "kind: diploma | coursework"; exit 1; }
    test ! -e "{{dir}}" || { echo "{{dir}} already exists"; exit 1; }
    mkdir -p "$(dirname "{{dir}}")"
    cp -R "{{ROOT}}/templates/{{kind}}" "{{dir}}"
    { printf "KPI := '%s'\n" "{{ROOT}}"; tail -n +2 "{{ROOT}}/templates/{{kind}}/justfile"; } > "{{dir}}/justfile"
    @echo "-> {{dir}}: заповніть {{ if kind == 'diploma' { 'meta.tex' } else { 'шапку main.tex' } }}, далі \`just all\`"

# Зібрати шаблони в тимчасовій папці й прогнати check
test:
    #!/usr/bin/env bash
    set -euo pipefail
    tmp=$(mktemp -d)
    for kind in diploma coursework; do
      just new $kind "$tmp/$kind" >/dev/null 2>&1
      if ! log=$(cd "$tmp/$kind" && just all 2>&1); then
        echo "$log" | tail -40; echo "$kind: збірка впала, див. $tmp/$kind"; exit 1
      fi
      out=$(cd "$tmp/$kind" && just check 2>/dev/null || true)
      # a fresh template may only fail on its \todo placeholders
      if echo "$out" | grep ': помилка:' | grep -vq 'заглушок'; then
        echo "$out" | grep ': помилка:' | grep -v 'заглушок'; echo "$kind: check знайшов помилки"; exit 1
      fi
      echo "$kind: зібрано, check без помилок (крім заглушок \todo — у свіжому шаблоні це норма)"
    done
    mkdir -p "$tmp/kpitable"
    latexmk -lualatex -silent -outdir="$tmp/kpitable" "{{ROOT}}/tests/tex/kpitable.tex" >/dev/null 2>&1 \
      || { grep -m5 -A3 '^!' "$tmp/kpitable/kpitable.log"; echo "kpitable: збірка впала"; exit 1; }
    if command -v pdftotext >/dev/null; then
      # grep -q quits on the first match; under pipefail the writer's SIGPIPE would fail the test.
      grep -q "Продовження таблиці 1.1" <<<"$(pdftotext "$tmp/kpitable/kpitable.pdf" -)" \
        || { echo "kpitable: немає «Продовження таблиці 1.1» на другій сторінці"; exit 1; }
      echo "kpitable: продовження на наступній сторінці є"
    fi
    mkdir -p "$tmp/decl"
    latexmk -lualatex -silent -outdir="$tmp/decl" "{{ROOT}}/tests/tex/declaration.tex" >/dev/null 2>&1 \
      || { grep -m5 -A3 '^!' "$tmp/decl/declaration.log"; echo "declaration: збірка впала"; exit 1; }
    if command -v pdftotext >/dev/null; then
      d="$tmp/decl/declaration.pdf"
      [ "$(pdfinfo "$d" | awk '/^Pages:/{print $2}')" = 2 ] || { echo "declaration: декларація не вмістилася на одну сторінку"; exit 1; }
      p1=$(pdftotext -f 1 -l 1 "$d" -); p2=$(pdftotext -f 2 -l 2 "$d" -)
      ! grep -q "Засвідчую" <<<"$p1" || { echo "declaration: на титулі лишилося «Засвідчую»"; exit 1; }
      grep -q "Декларація про дотримання академічної доброчесності" <<<"$p2" \
        || { echo "declaration: немає сторінки декларації"; echo "$p2" | head -5; exit 1; }
      grep -q "дотримувалась" <<<"$p2" || { echo "declaration: форма за статтю (gender = f)"; exit 1; }
      echo "declaration: титул без «Засвідчую», декларація на одній сторінці"
    fi
    mkdir -p "$tmp/fn"
    perl -e 'alarm 300; exec @ARGV' latexmk -lualatex -silent -cd -outdir="$tmp/fn" "{{ROOT}}/tests/tex/footnotes.tex" >/dev/null 2>&1 \
      || { echo "footnotes: збірка впала або зависла (виноска в заголовку)"; exit 1; }
    [ "$(grep -cF 'kpi@footnote{1}' "$tmp/fn/footnotes.aux")" = 3 ] \
      || { echo "footnotes: у .aux не 3 виноски на с. 1"; grep kpi@footnote "$tmp/fn/footnotes.aux"; exit 1; }
    echo "footnotes: виноска в заголовку збирається, сторінки виносок у .aux"
    mkdir -p "$tmp/bib"
    for t in bibliography alphabetical more; do
      latexmk -lualatex -silent -cd -outdir="$tmp/bib" "{{ROOT}}/tests/tex/bib/$t.tex" >/dev/null 2>&1 \
        || { grep -m5 -A3 '^!' "$tmp/bib/$t.log"; echo "bibliography ($t): збірка впала"; exit 1; }
      if command -v pdftotext >/dev/null; then
        pdftotext -layout "$tmp/bib/$t.pdf" - | sed 's/^ *//;s/  */ /g' | grep -E '^[0-9]+\) ' \
          | diff "{{ROOT}}/tests/tex/bib/expected-$t.txt" - \
          || { echo "bibliography ($t): список відрізняється від tests/tex/bib/expected-$t.txt"; exit 1; }
      fi
    done
    echo "bibliography: описи ДСТУ 8302, алфавітний порядок і крайні випадки як в еталонах"
    echo "OK. PDF шаблонів: $tmp"

# Архів для CTAN: build/kpi-thesis.zip (клас, пакети, документація, README, LICENSE)
ctan:
    #!/usr/bin/env bash
    set -euo pipefail
    rm -rf build/ctan build/kpi-thesis.zip
    mkdir -p build/ctan/kpi-thesis/doc build/doc
    TEXINPUTS="{{ROOT}}/tex//:" latexmk -lualatex -silent -outdir="{{ROOT}}/build/doc" docs/kpi-thesis-doc.tex >/dev/null \
      || { grep -m5 -A3 '^!' build/doc/kpi-thesis-doc.log; exit 1; }
    cp tex/*.cls tex/*.sty tex/*.bbx tex/*.cbx build/ctan/kpi-thesis/
    cp ctan/README.md LICENSE build/ctan/kpi-thesis/
    cp docs/kpi-thesis-doc.tex build/doc/kpi-thesis-doc.pdf build/ctan/kpi-thesis/doc/
    (cd build/ctan && zip -qrX ../kpi-thesis.zip kpi-thesis)
    unzip -l build/kpi-thesis.zip | tail -n +4 | sed '$d' | sed '$d' | awk '{print $4}'
    echo "-> build/kpi-thesis.zip"

# Перевірити архів і опис на сервері CTAN (нічого не публікує): just ctan-validate you@example.com
ctan-validate email: ctan
    #!/usr/bin/env bash
    set -euo pipefail
    e='{{email}}'
    sed "s|^\\\\email{}|\\\\email{$e}|" ctan/kpi-thesis.pkg > build/ctan/kpi-thesis.pkg
    cd build/ctan && PERL_LWP_SSL_CA_FILE="${PERL_LWP_SSL_CA_FILE:-/etc/ssl/cert.pem}" \
      ctan-o-mat --validate kpi-thesis.pkg

# Чи узгоджені версії: CHANGELOG, \Provides* у tex/, ctan/kpi-thesis.pkg, документація (just release-check v2.1.0)
release-check tag="":
    python3 scripts/release_check.py {{ if tag == "" { "" } else { "--tag " + tag } }}

# Подати реліз на CTAN: перевірки, архів, валідація на сервері, підтвердження, подання
ctan-submit email: release-check (ctan-validate email)
    #!/usr/bin/env bash
    set -euo pipefail
    grep -q '^\\update{true}' build/ctan/kpi-thesis.pkg || { echo "ctan/kpi-thesis.pkg: потрібен \\update{true}"; exit 1; }
    awk '/^\\begin{announcement}/,/^\\end{announcement}/' build/ctan/kpi-thesis.pkg
    read -r -p "Подати kpi-thesis $(sed -n 's/^\\version{\(.*\)}/\1/p' build/ctan/kpi-thesis.pkg) на CTAN від {{email}}? [y/N] " a
    [ "$a" = y ] || { echo "скасовано"; exit 1; }
    cd build/ctan && PERL_LWP_SSL_CA_FILE="${PERL_LWP_SSL_CA_FILE:-/etc/ssl/cert.pem}" \
      ctan-o-mat --submit kpi-thesis.pkg

# Zip шаблону курсової для Overleaf (Upload Project): build/kpi-thesis-coursework-overleaf.zip
overleaf:
    #!/usr/bin/env bash
    set -euo pipefail
    d=build/overleaf; rm -rf "$d" build/kpi-thesis-coursework-overleaf.zip; mkdir -p "$d"
    cp -R templates/coursework/main.tex templates/coursework/sources.bib templates/coursework/chapters "$d/"
    mkdir -p "$d/media" && touch "$d/media/.keep"
    cp tex/kpi-thesis.cls tex/kpi-thesis-*.sty tex/kpi-thesis-dstu.bbx tex/kpi-thesis-dstu.cbx "$d/"
    printf '%s\n' '$pdf_mode = 4;' "\$hash_calc_ignore_pattern{'xml'} = '^';" > "$d/latexmkrc"
    # Overleaf's free plan stops a compile after 10 s; a clean build is 4 passes and biber.
    # Overleaf runs latexmk -jobname=output: with these intermediate files it makes one pass.
    pre=$(mktemp -d); cp -R "$d"/. "$pre"
    (cd "$pre" && TEXMFHOME=/nonexistent latexmk -cd -jobname=output -interaction=batchmode -f -lualatex main.tex >/dev/null 2>&1) \
      || { echo "overleaf: шаблон не зібрався, див. $pre/output.log"; exit 1; }
    cp "$pre"/output.{aux,bbl,bcf,toc,kpistats,run.xml} "$d/"
    grep -v '^  "/' "$pre/output.fdb_latexmk" > "$d/output.fdb_latexmk"
    ! grep -q '"/' "$d/output.fdb_latexmk" || { echo "overleaf: абсолютні шляхи в output.fdb_latexmk"; exit 1; }
    rm -rf "$pre"
    (cd "$d" && zip -qrX ../kpi-thesis-coursework-overleaf.zip .)
    echo "-> build/kpi-thesis-coursework-overleaf.zip (Overleaf: New Project → Upload Project)"
