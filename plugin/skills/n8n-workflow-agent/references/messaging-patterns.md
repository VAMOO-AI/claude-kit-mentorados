# Fan-out, Ordem de Balões, Keep-Alive, Redis, Anti-Loop, Dedup

> Referência da skill `n8n-workflow-agent`. Carregue só quando o tema for esse.

## Multi-destination Workflows (Fan-out Anti-pattern)

**Cenário:** mesmo conteúdo precisa ser enviado pra N destinos (ex.: WhatsApp pra 2 pessoas do time, email pra 3 stakeholders, etc.).

### Anti-pattern: fan-out via items do Code node

Tentação: fazer o Code node de formatação retornar N items (1 por destino):

```javascript
// ERRADO: Code "Format Message" retornando N items
var destinos = ['5500999990001', '5500999990002'];
return destinos.map(function(n) {
  return { json: { number: n, text: 'mensagem' } };
});
```

**Por que falha:** o HTTP Send downstream roda N vezes (✓ correto), mas QUALQUER node downstream depois disso também processa N items. Postgres queries duplicam, IFs avaliam por item, etc. Bug silencioso de duplicação.

```
[Format Message N items] → [HTTP Send N runs ✓] → [Postgres Query N runs ❌] → [IF N evals ❌] → ...
```

### Pattern correto: N HTTP nodes paralelos

Format retorna 1 item. N HTTP nodes em paralelo consomem o mesmo item, cada um com `number` hardcoded:

```
[Format Message 1 item]
  ├→ [HTTP Send Destino A — number hardcoded] (terminal)
  ├→ [HTTP Send Destino B — number hardcoded] (terminal)
  └→ [Next node downstream — 1 item ✓]
```

Em `connections`, fan-out vai no MESMO `main[0]` array:

```javascript
'Format Message': { main: [[
  { node: 'HTTP Send Destino A',  type: 'main', index: 0 },
  { node: 'HTTP Send Destino B',  type: 'main', index: 0 },
  { node: 'Next Downstream Node', type: 'main', index: 0 }
]] }
```

### Build script helper

Pra gerar N HTTP send nodes programaticamente:

```javascript
const DESTINOS = ['5500999990001', '5500999990002'];

const sendNodes = DESTINOS.map((number, i) => ({
  id: 'send-' + i,
  name: 'Enviar Msg ' + (i === 0 ? 'A' : 'B'),  // ou label do destino
  type: 'n8n-nodes-base.httpRequest',
  typeVersion: 4.2,
  position: [X, BASE_Y + i * 200],  // Y staggered pra não cruzar
  parameters: {
    method: 'POST',
    url: 'https://provider/send',
    sendBody: true, contentType: 'json', specifyBody: 'json',
    jsonBody: '={{ JSON.stringify({ number: ' + JSON.stringify(number) + ', text: $json.text }) }}',
    options: { timeout: 15000, response: { response: { neverError: true, responseFormat: 'json' } } }
  },
  retryOnFail: true, maxTries: 3, waitBetweenTries: 3000,
  credentials: { httpHeaderAuth: CRED_PROVIDER },
  onError: 'continueRegularOutput'
}));
```

### Trade-off

- **Pro:** clareza arquitetural, fácil debug por destino, posições visuais distintas.
- **Con:** adicionar 3º destino requer novo node no build script.
- **Quando aceitar fan-out via items:** se TODO downstream depois do send for terminal (não houver continuação do workflow). Aí múltiplos items não atrapalham.

### Side-effect que deve rodar 1× a partir de um ramo de fan-out

**Cenário (real):** `Formatar Alerta` retorna N items (1 por número do time) → `Enviar Alerta` faz fan-out (N sends, terminal). Você quer ALÉM disso postar **uma** nota privada no Chatwoot da conversa do lead. Pendurar a chain da nota direto no formatador (ou no send) faz ela rodar **N vezes** → N notas duplicadas (é o mesmo anti-pattern: N items processados por todo downstream).

**Fix:** um Code node de **colapso** no início do ramo da nota, que reduz pra 1 item:

```js
// Nota Alerta - 1 item
return [$input.first()];
```

Wire: `Formatar Alerta → [Enviar Alerta (consome N, fan-out), Colapsa→1 (consome 1)]`; a chain do side-effect (`Busca Contato → Busca Conversa → Postar`) sai do Colapsa. Referencie o conteúdo via `$('Formatar Alerta').first().json.<campo>` (estável, item[0]). Side-effects do Chatwoot: `onError: continueRegularOutput` em todos pra não derrubar o alerta (que é terminal).

---

---

## Ordem de Balões Múltiplos (Wait com delay variável EMBARALHA — CRÍTICO)

**Cenário:** agente IA retorna `{messages: [balão1, balão2, balão3]}` e o workflow envia cada balão como mensagem WhatsApp separada (saudação → apresentação → pergunta). A ORDEM importa — saudação precisa chegar antes da pergunta.

### Anti-pattern (real): fan-out de N items num Wait com delay proporcional ao texto

```
📨 Dividir Mensagens (N items) → ⏱️ Wait (amount = text.length * 0.025) → 📤 Enviar UAZAPI
```

**Por que embaralha:** os N items entram no Wait **ao mesmo tempo**, e cada um espera seu próprio tempo **a partir do mesmo instante** (delay absoluto, NÃO cumulativo). Como o tempo é proporcional ao tamanho do texto, **o balão mais curto dispara primeiro**.

**Sintoma real:** 3 balões enviados, chegam na ordem 3-1-2 porque a pergunta (texto curto) tinha o menor delay:

| Balão | Texto | len | delay | Chegada |
|---|---|---|---|---|
| 3 (pergunta) | "Você já é cliente...?" | ~80 | ~2 s | 1º ❌ |
| 1 (saudação) | "Olá! Seja bem-vindo..." | ~100 | ~2,5 s | 2º |
| 2 (apresentação) | "Vou te ajudar..." | ~110 | ~2,8 s | 3º |

A ordem de chegada = ordenação por tamanho de texto. Diagnóstico: se a permutação observada bate com sort-by-length, é esse bug (previsão, não coincidência).

### Fix correto: loop sequencial com `splitInBatches`

```
📨 Dividir Mensagens (+typing_ms por balão)
   → 🔁 Loop Chunks (splitInBatches v3, batch=1)
       ├─[out 0 = done]→ Logger / log final (roda 1x)
       └─[out 1 = loop]→ 📤 Enviar UAZAPI → ⏱️ Wait 1s (fixo) → volta pro Loop Chunks
```

**Por que é o fix certo (não só *um* fix):** só **um item flui por vez**, então a ordem é garantida INDEPENDENTE de como o n8n trata o Wait em batches. Remove toda dependência da semântica do Wait multi-item.

**Connections (splitInBatches v3):** `out 0 = done`, `out 1 = loop`. Erro clássico é inverter — o branch de envio é o **out 1**, o de finalização é o **out 0**.

```js
'🔁 Loop Chunks': { main: [
  [ { node: 'Logger', type: 'main', index: 0 } ],          // out 0 = done (1x)
  [ { node: '📤 Enviar UAZAPI', type: 'main', index: 0 } ] // out 1 = loop body
] },
'📤 Enviar UAZAPI': { main: [[ { node: '⏱️ Wait 1s', type: 'main', index: 0 } /*, log por-item*/ ]] },
'⏱️ Wait 1s': { main: [[ { node: '🔁 Loop Chunks', type: 'main', index: 0 } ]] }  // loop-back
```

**Logging:** se um node de log grava **uma linha por balão** (`$json.text` do item atual), ele fica DENTRO do loop body (off Enviar UAZAPI). Se grava o resumo **1x por turno**, vai no branch done (out 0).

### "digitando…" nativo da UAZAPI em vez de travar o workflow

Não use o Wait do n8n pra simular digitação — ele bloqueia o workflow e não mostra "digitando…" no WhatsApp. Use o parâmetro `delay` (ms) no payload `/send/text`, calculado no Dividir:

```js
var typingMsPerChar = 35, typingMin = 1200, typingMax = 6000;
return messages.map(function(msg, index) {
  var text = (msg && msg.text) ? msg.text : msg;
  var dur = Math.min(typingMax, Math.max(typingMin, String(text).length * typingMsPerChar));
  return { json: { text: text, phoneNumber: phoneNumber, typing_ms: dur, /* ... */ } };
});
```

```
// 📤 Enviar UAZAPI jsonBody
={{ JSON.stringify({ number: $json.phoneNumber, text: $json.text, delay: $json.typing_ms }) }}
```

O `delay` faz a UAZAPI exibir "digitando…" por essa duração ANTES de enviar — natural e por balão. O `⏱️ Wait 1s` do loop vira só um pacer fixo entre envios. Sempre adicionar `retryOnFail: true, maxTries: 3` no Enviar — sem isso, um balão que falha some calado.

### Alternativa lighter-touch (delay cumulativo, sem loop)

Calcular no Dividir um delay **cumulativo** (`balão[i].delay = soma dos anteriores + o próprio`), monotônico crescente por índice → dispara em ordem. Menos nodes, mas ainda depende da semântica do Wait multi-item (frágil). Prefira o loop.

---

---

## Keep-Alive (janela de 24h da Meta)

A janela de 24h abre e renova quando o **cliente** manda mensagem; mensagem da empresa não a estende. O keep-alive só serve para provocar uma resposta antes de ela fechar: um envio por janela, enquanto `now - last_inbound_at < 24h`. Fechada a janela, só template aprovado. A UAZAPI não tem essa janela ([uazapi.md](uazapi.md)). Antes de cada envio, confira `nao_contatar` (`guardrails-ia.md`) e se o dono do canal ainda é a IA (`/kit-vamoo:whatsapp-inbox-stack` #13).

---

---

## Redis (Pausa IA + Debounce)

### Pausa IA

```
Key: PAUSA_{AGENTE}_{phone}
Value: "1"
TTL: 3600 (1h default)
```

Verificar **depois** de gravar o inbound: key existe → grava e não responde. Handoff para humano não usa esta chave: é `UPDATE` explícito no dono do canal, sem TTL (`/kit-vamoo:whatsapp-inbox-stack` #13); com TTL, o fio volta para a IA no meio da conversa humana. A chave com TTL fica para a pausa do anti-loop (§ Anti-Loop Detector).

### Debounce + Concatenação

Tudo no Redis. Em `staticData` não funciona: durante o Wait, uma execução não vê a mensagem que a outra guardou (§ O que o `staticData` guarda).

```
Redis Push    lista CONCAT_{AGENTE}_{phone} ← texto, com Tail ligado (ordem de chegada)
Redis Set     DEBOUNCE_{AGENTE}_{phone} = messageId, com Expire de 60s
Wait 2-4s
Redis Get     DEBOUNCE_{AGENTE}_{phone}
IF valor = messageId desta execução?
  não → fim: a mensagem mais nova responde por todas
  sim → Redis Get CONCAT_{AGENTE}_{phone} (Key Type: List, Name: lista) → Redis Delete da mesma chave → Junta
```

```js
// Junta. Lista vazia: outra execução apagou a chave logo depois deste Push, então vale a mensagem desta.
var lista = $('Lê a lista').first().json.lista || [];
if (!lista.length) lista = [$('Normaliza').first().json.message];
return [{ json: { mensagem: lista.slice(-5).join(' ').trim() } }];
```

---

---

## Anti-Loop Detector (Spiral de Agradecimento)

**Cenário:** o cliente do outro lado pode ser outro bot/IA comercial ou um agente humano usando script. Eles entram em ciclo de "obrigado / por nada / fico à disposição / valeu", e o seu agente IA responde indefinidamente — queimando janela do WhatsApp e gerando interações inúteis.

### Defesa em camadas

**Camada 1 (prompt):** instruir o agente IA a não repetir agradecimentos. Adicionar seção `<anti_loop_agradecimento>` no system prompt:

```
REGRA DURA:
- Se sua última resposta foi cordialidade vazia E o lead respondeu com OUTRA cordialidade,
  NÃO responda com mais um "obrigado". Em vez disso:
    a) Avance com algo concreto (pergunta, agendamento, próximo passo), OU
    b) Encerre com UMA frase final tipo "Por nada, fico por aqui — quando precisar
       de algo concreto, é só me chamar. Abraço!" e NÃO responda mais.

LIMITE NUMÉRICO: nunca mais que 2 mensagens consecutivas que sejam apenas
agradecimento. Na 3ª, ou avança ou encerra — nunca mais um "obrigado" puro.
```

Não confiável sozinho — LLMs derrapam em conversas longas.

**Camada 2 (workflow):** Code node de detecção + IF + Redis pause (hard limit).

### Topologia

```
Resposta → [NEW] Loop Detector → [NEW] Loop Goodbye? IF
                                  → true (count >= 3) → Redis Set Pausa Loop (TTL 7d) → Check Transferencia
                                  → false → Check Transferencia
```

`Check Transferencia` recebe de ambos os branches. O fluxo segue normal — quando count atinge o limite, a node detector REPLACE a resposta com mensagem de despedida E ativa Redis pause antes de enviar.

### Loop Detector (Code node)

```js
// Detect thanks-spiral and replace response with goodbye + activate Redis pause.
// Counter persisted in workflow staticData (per phone).
var input = $input.first().json || {};
var staticData;
try { staticData = $getWorkflowStaticData("global"); } catch (e) { staticData = {}; }

var phone = "";
try { phone = $("Normaliza").first().json.lead.numero || ""; } catch (e) { phone = ""; }

// Extract response array (handle multiple formats)
function extractRespostaArray(item) {
  if (!item) return [];
  if (Array.isArray(item.resposta)) return item.resposta;
  if (typeof item.resposta === "string") return [item.resposta];
  return [];
}
var arr = extractRespostaArray(input);
var combined = arr.join(" ").toLowerCase().trim();

// Patterns for "thanks-only" responses (PT-BR; adapt for your language)
var thanksRegex = /^(\s*[\.,!]*\s*)*(obrigad|valeu|sem problema|conte comigo|fico (a|à) disposi|estou (a|à) disposi|por nada|de nada|imagina|tamb(é|e)m agrade|agrade(c|ç)o|tudo certo|combinado|fico no aguardo|igualmente|abra(c|ç)o)/i;
var isThanks = combined.length > 0 && combined.length < 280 && thanksRegex.test(combined);

var key = "thanksLoop_" + phone;
var count = staticData[key] || 0;
var loopGoodbye = false;

if (isThanks) {
  count = count + 1;
  staticData[key] = count;
  if (count >= 3) {
    loopGoodbye = true;
    staticData[key] = 0;  // reset after triggering
  }
} else {
  // Reset on any non-thanks response
  staticData[key] = 0;
}

if (loopGoodbye) {
  var goodbye = "Por nada, sempre à disposição! Vou ficar por aqui — quando tiver alguma demanda concreta, é só me chamar. Abraço! 🤝";
  input.resposta = [goodbye];
  input.output = goodbye;
}

input.loopGoodbye = loopGoodbye;
input.thanksCount = staticData[key] || 0;
return [{ json: input }];
```

### IF + Redis pause

```js
// Loop Goodbye? (IF node)
{ leftValue: "={{ $json.loopGoodbye }}", rightValue: true, operator: { type: 'boolean', operation: 'equals' } }
```

```js
// Redis Set Pausa Loop (Redis node)
// Mesma chave da § Pausa IA, a que o fluxo lê depois de gravar o inbound; com outra, a pausa nunca é vista.
// <AGENTE> = o nome fixo do agente no workflow (ex.: PAUSA_SDR_<phone>).
{
  operation: 'set',
  key: '=PAUSA_<AGENTE>_{{ $("Normaliza").first().json.lead.numero }}',
  value: 'true',
  keyType: 'string',
  expire: true,
  ttl: 604800,  // 7 days
}
```

### Comportamento

| Evento | Ação |
|---|---|
| 1ª resposta com thanks-only | passa normal (count=1) |
| 2ª thanks-only consecutiva | passa normal (count=2) |
| 3ª thanks-only consecutiva | resposta substituída por goodbye, Redis pause 7d ativado, mensagem enviada normal, depois silêncio total |
| Qualquer non-thanks | counter reseta |

**Por que count=3 dispara goodbye:** o usuário quer "máximo 2 agradecimentos". A 3ª seria a "uma a mais" — a gente força essa 3ª virar o goodbye final em vez de mais um "obrigado".

**Counter scope:** `staticData['thanksLoop_' + phone]` é por workflow + por phone.

### O que o `staticData` guarda

`$getWorkflowStaticData` fica no banco do n8n, na linha do workflow: sobrevive a restart e a PUT que não mande o campo `staticData`.

- **Grava só no fim da execução**, se algo mudou. Execução que morre no meio (restart, crash) perde o que escreveu.
- **Execução manual não grava.** Teste pelo gatilho de produção, com o workflow publicado.
- **Execução com erro:** a documentação só promete gravar quando dá certo; no código (1.70, 2.0.0 e 3.7.6) grava também com erro. Não dependa de nenhum dos dois.
- **Concorrência:** cada execução carrega uma cópia no início e grava o objeto inteiro no fim. Em execuções simultâneas a última a terminar vence, mesmo entre telefones diferentes. Estado que não pode se perder vai para Postgres ou Redis.

---

---

## Dedup de Mensagens

UAZAPI pode enviar o mesmo webhook 2+ vezes:

```js
var fs = require('fs');
var lockFile = '/tmp/dedup_' + messageId + '.lock';
try {
  fs.writeFileSync(lockFile, '1', { flag: 'wx' }); // wx = falha se o arquivo existe
} catch(e) {
  // Só EEXIST é duplicata. Disco cheio ou permissão negada não podem deixar o agente mudo:
  // a mensagem segue, e o erro vai para o log.
  if (e.code === 'EEXIST') return [{ json: { skip: true, reason: 'duplicate' } }];
  console.log('dedup indisponível (' + e.code + '); seguindo sem dedup');
}
```

Este lock em `/tmp` só vale com **um** processo do n8n. Em queue mode, cada worker tem o
próprio `/tmp`, e a duplicata que cai em outro worker passa. Nesse caso faça o dedup no Redis
(`SET dedup:<messageId> 1 NX EX 86400`: se a resposta não for `OK`, é duplicata) ou numa
tabela com `message_id` único (`INSERT … ON CONFLICT DO NOTHING RETURNING`; sem linha
devolvida, é duplicata).

---
