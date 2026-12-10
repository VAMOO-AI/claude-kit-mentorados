#!/usr/bin/env bash
# Varredura de skill de TERCEIRO antes de instalar (SS-2 da auditoria de 09/12/2026; o
# catálogo do SkillSpector foi a referência). Não substitui a leitura humana que a skill
# `skills-projeto` manda fazer: aponta onde ler com mais cuidado.
#
#   skill-terceiro-check.sh <pasta-da-skill-ou-do-pacote>
#
# Procura, em todo arquivo de texto da pasta:
#   1. `!` seguido de crase: no corpo de um SKILL.md isso executa shell quando a skill
#      carrega, fora de qualquer hook. Aqui sem a folga do gate do kit
#      (test-skill-sem-injecao.sh), que é smoke test de primeira parte: qualquer `!` + crase
#      é listado, e quem lê decide;
#   2. unicode invisível, que esconde instrução do leitor humano: zero-width (200B-200D,
#      2060, FEFF), bidi (200E, 200F, 061C, 202A-202E, 2066-2069), bloco de tags
#      (E0000-E007F), seletores de variação do suplemento (E0100-E01EF), 00AD, 3164, 2061-2064
#      e 180E. Exceção: emoji legítimo. ZWJ (200D) entre dois emoji (🧑‍💻, ❤️‍🔥, com tom de
#      pele ou VS16 no meio) e tags na bandeira de subdivisão (🏴 + tags + E007F) não contam.
#      A versão da fase 1 da auditoria dava 4 falsos positivos em emoji assim;
#   3. executáveis anexos (script, binário, hooks.json): a leitura do SKILL.md não cobre o
#      que eles rodam. A lista sai sempre, para você abrir cada um.
#
# Saída: arquivo:linha:coluna e o que achou. Exit 1 com achado em 1 ou 2, 0 sem achado (a
# lista do 3 sai mesmo assim), 2 erro de uso. Precisa de node (pré-requisito do kit).
set -uo pipefail

[ $# -eq 1 ] || { sed -n '2,8p' "$0" | sed 's/^# \{0,1\}//'; exit 2; }
DIR="$1"
[ -d "$DIR" ] || { echo "pasta não encontrada: $DIR" >&2; exit 2; }
command -v node >/dev/null 2>&1 || { echo "node é pré-requisito" >&2; exit 2; }

node - "$DIR" <<'JS'
'use strict';
const fs = require('fs'), path = require('path');
const raiz = process.argv[2];
const arquivos = [];
(function anda(d) {
  for (const e of fs.readdirSync(d, { withFileTypes: true })) {
    if (e.name === '.git' || e.name === 'node_modules') continue;
    const p = path.join(d, e.name);
    if (e.isDirectory()) anda(p);
    else if (e.isFile()) arquivos.push(p);
  }
})(raiz);

const invisivel = (c) =>
  (c >= 0x200B && c <= 0x200F) || c === 0x2060 || c === 0xFEFF || c === 0x061C ||
  (c >= 0x202A && c <= 0x202E) || (c >= 0x2066 && c <= 0x2069) ||
  (c >= 0xE0000 && c <= 0xE007F) || (c >= 0xE0100 && c <= 0xE01EF) ||
  c === 0x00AD || c === 0x3164 || (c >= 0x2061 && c <= 0x2064) || c === 0x180E;
const pict = /\p{Extended_Pictographic}/u;
const ehEmoji = (c) => c !== undefined && pict.test(String.fromCodePoint(c));
// O que pode vir entre o emoji e o ZWJ: tom de pele, VS16, keycap.
const modificador = (c) => (c >= 0x1F3FB && c <= 0x1F3FF) || c === 0xFE0F || c === 0x20E3;

const exec = [];
let achados = 0;
const rel = (p) => path.relative(raiz, p) || path.basename(p);
for (const f of arquivos) {
  const buf = fs.readFileSync(f);
  const st = fs.statSync(f);
  const nome = path.basename(f);
  const binario = buf.subarray(0, 8000).includes(0);
  if ((st.mode & 0o111) || binario || /\.(sh|bash|zsh|py|js|mjs|cjs|ts|rb|pl|ps1|exe|dll|so|dylib)$/i.test(nome) ||
      nome === 'hooks.json' || buf.subarray(0, 2).toString() === '#!') {
    exec.push(rel(f) + (binario ? ' (binário)' : ''));
  }
  if (binario) continue;
  const linhas = buf.toString('utf8').split('\n');
  linhas.forEach((linha, i) => {
    let col = linha.indexOf('!`');
    while (col >= 0) {
      console.log(`${rel(f)}:${i + 1}:${col + 1}: exclamação + crase (executa shell no carregamento se estiver no corpo de SKILL.md)`);
      achados++;
      col = linha.indexOf('!`', col + 1);
    }
    const cps = Array.from(linha).map((s) => s.codePointAt(0));
    let bandeira = false;
    cps.forEach((c, j) => {
      // Bandeira de subdivisão: 🏴 + tags E0020-E007E + E007F (cancel tag).
      if (c === 0x1F3F4) { bandeira = true; return; }
      if (bandeira && c >= 0xE0020 && c <= 0xE007F) { if (c === 0xE007F) bandeira = false; return; }
      bandeira = false;
      if (!invisivel(c)) return;
      if (c === 0x200D) {
        let k = j - 1;
        while (k >= 0 && modificador(cps[k])) k--;
        if (ehEmoji(cps[k]) && ehEmoji(cps[j + 1])) return;
      }
      const hex = c.toString(16).toUpperCase().padStart(4, '0');
      console.log(`${rel(f)}:${i + 1}:${j + 1}: unicode invisível U+${hex}`);
      achados++;
    });
  });
}
console.log('');
if (exec.length) {
  console.log(`executáveis anexos (${exec.length}): abra e leia cada um antes de instalar`);
  for (const e of exec) console.log('  ' + e);
} else {
  console.log('executáveis anexos: nenhum');
}
console.log(achados ? `${achados} achado(s): leia cada linha acima antes de instalar` : 'sem exclamação + crase nem unicode invisível');
process.exit(achados ? 1 : 0);
JS
