# 04 · Rate limit, quota e superfície pública

Autenticação responde "quem é você". Rate limit responde "quantas vezes você pode
fazer isso". Sem o segundo, uma conta legítima comprometida vale tanto quanto uma
brecha — e sai mais caro, porque ninguém desconfia de tráfego autenticado.

O gatilho de "precisa de limite" não é "é público". É **"custa alguma coisa"**:
dinheiro (LLM, SMS, WhatsApp), reputação (e-mail, disparo) ou tempo de CPU do
banco.

## Contrato

- [ ] **Toda superfície pública tem rate limit por identidade** (IP, telefone,
      chave de API — o que existir).
- [ ] **Toda chamada que custa dinheiro tem teto por usuário e por janela.**
- [ ] **Chamada de LLM tem `max_tokens` explícito.** Sempre.
- [ ] **Gasto acumulado de IA tem teto próprio, consultado ANTES da chamada.**
      Rate limit por identidade não alcança worker autônomo — ele não tem
      usuário. Bateu o teto, o sistema pausa e avisa; não degrada em silêncio.
- [ ] **Webhook público valida segredo com comparação em tempo constante**, no
      header — nunca em query string, nunca em body.
- [ ] **Função sem verificação de JWT está em allowlist explícita**, e cada uma
      tem auth própria *provada*.
      O `verify_jwt` que vale é o do deploy, não o do `config.toml`: o
      `scripts/deploy-diff.sh` compara as functions no ar (Management API) com a pasta
      e com o declarado, e acusa a função publicada sem pasta (código morto no ar).
- [ ] Job agendado autentica com segredo próprio, não com a anon key.
- [ ] Falha de limite retorna `429` com `Retry-After`, e é logada.
- [ ] **O login tem limite próprio, por IP e por identidade.** O gatilho deste
      pilar é "custa alguma coisa" — e tentar senha não custa nada, por isso o
      login escapa da regra geral e precisa da linha dele.
- [ ] **Falha repetida escala a resposta**: atraso, desafio (CAPTCHA/Turnstile)
      e bloqueio temporário da identidade, não só do IP.
- [ ] **Login, cadastro e "esqueci a senha" respondem igual para conta que
      existe e conta que não existe** — mensagem e tempo.

## Como implementar

**Uma rota com limite não protege a outra.** O check antigo deste pilar via um
429 em qualquer lugar e saía "medido"; num pentest real o login tinha limite e
a busca do inbox, o lookup por telefone e o link por token não tinham. O
`collect.sh` roda o `rotas-next.py`, que lê cada route handler do Next com os
imports locais e o middleware/proxy (lista de rotas públicas e exclusão do
matcher) e separa: rota pública com token no caminho, busca, escrita ou
chamada paga sem limite (MEDIUM); rota com sessão que faz busca livre ou
consulta em lote (LOW); segredo de máquina que autentica rotas de duas ou mais
famílias (LOW). A RPC `SECURITY DEFINER` que `anon` executa é rota pública sem arquivo
de rota: o `collect.sh` lê o estado efetivo das migrations (`familias-rpc.py` da
auditoria-seguranca, com o grant padrão do Supabase) e acusa (MEDIUM) a que não chama um
limitador no corpo.

```bash
python3 -I "${CLAUDE_PLUGIN_ROOT}/skills/baseline/scripts/rotas-next.py" --root . | grep '04'
```

**Rate limit no Supabase — a versão que não precisa de Redis.** Uma tabela, um
índice e uma função; o custo é uma linha por janela.

```sql
create table if not exists public.rate_limit_hits (
  bucket      text        not null,          -- 'ai-chat:<user_id>'
  window_start timestamptz not null,
  hits        int         not null default 0,
  primary key (bucket, window_start)
);
-- RLS ligada e sem policy: só a função (definer) escreve. Tabela nova em `public`
-- nasce com grant para anon e authenticated; sem isto o browser lê e zera o contador.
alter table public.rate_limit_hits enable row level security;
revoke all on public.rate_limit_hits from anon, authenticated;

create or replace function public.rate_limit_take(
  p_bucket text, p_limit int, p_window interval default '1 hour')
returns boolean language plpgsql security definer set search_path = '' as $$
declare
  v_seg double precision := greatest(extract(epoch from p_window), 1);
  v_start timestamptz; v_hits int;
begin
  -- início da janela corrente, no tamanho pedido em p_window
  v_start := to_timestamp(floor(extract(epoch from clock_timestamp()) / v_seg) * v_seg);
  insert into public.rate_limit_hits (bucket, window_start, hits)
       values (p_bucket, v_start, 1)
  on conflict (bucket, window_start)
       do update set hits = public.rate_limit_hits.hits + 1
    returning hits into v_hits;
  -- limpeza amostrada; janela maior que 7 dias pede um teto maior aqui
  if random() < 0.01 then
    delete from public.rate_limit_hits where window_start < clock_timestamp() - interval '7 days';
  end if;
  return v_hits <= p_limit;
end $$;
-- Função nova em `public` nasce executável por anon e authenticated (default privileges do
-- Supabase), e `revoke ... from public` sozinho não tira esse grant. Sem as duas linhas
-- abaixo, qualquer um chama /rest/v1/rpc/rate_limit_take com o bucket de outra pessoa
-- ('login:<e-mail>') e tranca a conta dela.
revoke all on function public.rate_limit_take(text, int, interval) from public, anon, authenticated;
grant execute on function public.rate_limit_take(text, int, interval) to service_role;
```

A função só é chamada do servidor, com o cliente `service_role`. Prove depois de aplicar:
`select has_function_privilege('anon', 'public.rate_limit_take(text,int,interval)', 'execute')`
tem de devolver `false`.

`clock_timestamp()`, não `now()`: dentro de uma transação `now()` é constante, e
uma função de limite que enxerga o tempo congelado conta errado no lote.

Na edge function:

```ts
const { data: ok } = await admin.rpc('rate_limit_take', {
  p_bucket: `ai-chat:${user.id}`, p_limit: 50, p_window: '1 hour',
})
if (!ok) return new Response(
  JSON.stringify({ error: 'rate_limited' }),
  { status: 429, headers: { 'Retry-After': '3600', 'Content-Type': 'application/json' } })
```

No route handler do Next, a mesma função. A chave é o usuário quando há sessão
e o IP quando não há. Na Vercel, o IP vem de `ipAddress()` do
`@vercel/functions` (ou `x-real-ip`, que a borda reescreve); fora dela,
`x-forwarded-for` é do cliente e se forja sem proxy confiável na frente.

```ts
// src/lib/limite.ts — chamado no topo do handler, antes de qualquer consulta
import { ipAddress } from '@vercel/functions'
import { admin } from './supabase-admin'   // cliente service_role do projeto

export async function limitar(chave: string, limite: number, janela: string) {
  const { data: ok } = await admin.rpc('rate_limit_take', {
    p_bucket: chave, p_limit: limite, p_window: janela,
  })
  return ok ? null : new Response(JSON.stringify({ error: 'rate_limited' }), {
    status: 429, headers: { 'Retry-After': '60', 'Content-Type': 'application/json' },
  })
}

// rota por token: o limite vem ANTES do 404/403, senão o oráculo responde rápido
export async function GET(req: Request, { params }: { params: Promise<{ token: string }> }) {
  const bloqueio = await limitar(`roteiro:${ipAddress(req) ?? 'sem-ip'}`, 60, '1 minute')
  if (bloqueio) return bloqueio
  const { token } = await params
  // ...
}
```

Busca livre com sessão: chave `busca:<user_id>`, e o termo com tamanho mínimo e
sem curinga cru (`%`, `_`) antes de chegar no `ilike`.

**Teto de LLM — três limites, não um:**

```ts
// 3) teto de gasto acumulado — consultado ANTES de chamar, não depois
const gasto = await gastoDoPeriodo()             // soma de custo_usd em ai_calls
if (gasto >= Number(env.AI_MONTHLY_BUDGET_USD)) {
  await pausarSistema('ai_budget_exceeded')      // pausa geral + alerta
  throw new OrcamentoEstouradoError(gasto)
}

const res = await openai.chat.completions.create({
  model, messages,
  max_tokens: 1500,          // 1) teto por chamada — impede resposta infinita (modelo sem thinking)
})
// 2) teto por usuário/janela via rate_limit_take acima — impede mil chamadas
```

O 1500 é teto para modelo sem thinking. No Opus 5.5, no Opus 5.6 e no Sonnet 5.6 o thinking não
desliga e conta dentro do `max_tokens`, mesmo sem aparecer na resposta: um teto dimensionado para modelo sem
thinking corta a resposta no meio (`stop_reason: "max_tokens"`). Para turno longo, comece em
64K, com streaming (acima de ~16K a chamada sem streaming estoura o timeout HTTP do SDK), e
ajuste pelo `usage.output_tokens` medido. Para gastar menos, baixe o `effort`, não o
`max_tokens`: o modelo não enxerga o teto, então teto apertado corta a resposta em vez de
encurtar o raciocínio.

`max_tokens` sozinho não protege: mil chamadas de 1500 tokens custam o mesmo que
uma de 1.5M. Os três limites são ortogonais e todos são necessários.

Os dois primeiros são **por identidade** — e é exatamente isso que falta num
worker que classifica, resume ou prospecta sozinho: não há usuário a limitar, o
único limite dele é dinheiro. Quem não consulta o gasto antes da chamada
descobre o loop pela fatura. E o corte tem que **pausar**: cair para um modelo
mais barato em silêncio troca uma conta alta por uma queda de qualidade que
ninguém liga à causa.

**Segredo de webhook — comparação em tempo constante:**

```ts
function secretMatches(provided: string | null, expected: string): boolean {
  if (!provided || provided.length !== expected.length) return false
  let diff = 0
  for (let i = 0; i < expected.length; i++) diff |= provided.charCodeAt(i) ^ expected.charCodeAt(i)
  return diff === 0
}

const ok = secretMatches(req.headers.get('x-app-secret'), Deno.env.get('APP_SECRET')!)
if (!ok) return new Response('unauthorized', { status: 401 })
```

Header, sempre. Query string vaza em log de proxy, em Referer e no histórico.

**Allowlist de `verify_jwt = false` — no CI, não no dashboard:**

```bash
PUBLIC_FUNCTIONS="webhook-provedor status-callback oauth-callback"
for fn in supabase/functions/*/; do
  name=$(basename "$fn")
  case " $PUBLIC_FUNCTIONS " in
    *" $name "*) supabase functions deploy "$name" --no-verify-jwt ;;
    *)           supabase functions deploy "$name" ;;
  esac
done
```

Duas coisas que isso resolve: a lista de exceções fica versionada e revisável em
PR, e **deploy sem `config.toml` reseta `verify_jwt` para `true`** — o que quebra
o webhook em silêncio se a exceção só existia no dashboard.

Cada nome nessa lista precisa de uma linha no contrato dizendo **qual** auth
própria ele tem. Sem isso, a allowlist vira a lista de portas abertas.

### Força bruta em autenticação

Cem tentativas de senha não custam dinheiro, não queimam reputação e mal
aparecem no CPU do banco — passam por baixo do gatilho deste pilar inteiro. É
por isso que precisam de item próprio: sem ele, o endpoint mais atacado da
aplicação é o único sem limite.

Três camadas, e a de baixo não substitui a de cima:

1. **Borda** — regra de taxa no CDN/WAF sobre a rota de login (ex.: 5 tentativas
   por minuto por IP) + desafio quando estourar. É a única que segura tráfego
   distribuído antes de custar backend.
2. **Provedor de auth** — o limite nativo, que quase ninguém confere. No Supabase
   ele existe e é configurável (e-mail, SMS, token, verificação); confirme o
   valor em vigor em vez de supor o default.
3. **Aplicação** — bloqueio progressivo por identidade. IP sozinho não protege:
   uma botnet distribui um IP por tentativa e nenhum estoura o limite. Conte por
   `(identidade, janela)` também.

**Enumeração de usuário é a metade esquecida.** "E-mail não cadastrado" e
"senha incorreta" entregam a base de e-mails válidos sem nenhuma senha
descoberta — e o cadastro entrega a mesma coisa com "e-mail já em uso". Resposta
única para os dois casos, e cuidado com o **tempo**: comparar hash só quando o
usuário existe vaza a resposta pelo relógio.

Limite de login é evento de segurança: `429` no login vai para o alerta do
pilar `06`, não para o ruído.

## Como provar

```bash
# funções sem verificação de JWT vs allowlist declarada
grep -rn 'PUBLIC_FUNCTIONS=' .github/workflows/ 2>/dev/null
ls supabase/functions/

# cada uma valida segredo? (procure a checagem, não a variável)
for d in supabase/functions/*/; do
  n=$(basename "$d")
  if grep -qE 'headers\.get\(|verifySecret|secretMatches|timingSafeEqual' "$d/index.ts" 2>/dev/null
    then echo "OK   $n"; else echo "SEM  $n"; fi
done

# chamada de LLM sem teto
grep -rn 'chat.completions.create\|generateContent\|messages.create' supabase/functions/ src/ \
  | while read -r l; do f=${l%%:*}; grep -qE 'max_tokens|maxOutputTokens|max_output_tokens' "$f" \
  || echo "SEM max_tokens: $f"; done

# rate limit existe em algum lugar?
grep -rniE 'rate_limit|ratelimit|429|Retry-After' supabase/functions/ | grep -v node_modules | head
```

Teste vivo do limite (só em ambiente autorizado pelo contrato):

```bash
for i in $(seq 1 30); do
  curl -s -o /dev/null -w '%{http_code} ' "https://$REF.supabase.co/functions/v1/<fn>" \
    -H "Authorization: Bearer $TOKEN"
done; echo
# esperado: uma sequência de 200 e depois 429. Só 200 = não tem limite, desde que a
# função devolva 429 quando limita (confira no código antes de concluir).

# o login tem limite? (a rota mais atacada é a que mais fica de fora)
grep -rniE 'signin|sign_in|login|signInWithPassword|authenticate' src/ api/ supabase/functions/ 2>/dev/null \
  | grep -viE 'test|spec' | head
```

**A prova do login depende de como ele responde quando limita.** Leia isso no
código antes de mandar a primeira tentativa:

- **Route handler ou API própria que devolve `429`:** cem tentativas viram `429`
  antes do fim.
- **Server Action:** o HTTP é 200 sempre, com senha certa, errada ou bloqueada.
  O bloqueio é um corpo de erro próprio, e "só 200 nas cem" não diz nada. Quem
  decide é o corpo (a mensagem de bloqueio aparece antes da tentativa N?) e, com
  acesso ao banco, o contador lido por `select`.

Nos dois formatos vale a regra 2 de [veredito.md](veredito.md): prova negativa
precisa de controle positivo. Sem um caso que você sabe que limita (o teto lido
no código e atingido de propósito, numa conta de teste), "não vi bloqueio" é
`nao_medido`, não "sem limite".

```bash
# route handler com 429 (só em ambiente autorizado pelo contrato, com conta de teste)
for i in $(seq 1 100); do
  curl -s -o /dev/null -w '%{http_code} ' -X POST "https://<host>/auth/login" \
    -H 'content-type: application/json' -d '{"email":"nao-existe@exemplo.com","password":"x"}'
done; echo
# paridade da mensagem: o corpo é igual para conta que existe e que não existe?
curl -s -X POST "https://<host>/auth/login" -H 'content-type: application/json' \
  -d '{"email":"<conta-de-teste>@exemplo.com","password":"x"}'
curl -s -X POST "https://<host>/auth/login" -H 'content-type: application/json' \
  -d '{"email":"nao-existe@exemplo.com","password":"x"}'
# corpos diferentes = enumeração de usuário. Diferença de tempo só conta medida em pares
# alternados, com repetição: uma chamada de cada não separa o vazamento do ruído da rede.
```

**O login próprio não é a única porta.** Com Supabase Auth, o "esqueci a senha" é o
`/auth/v1/recover` do GoTrue, e o desafio é o CAPTCHA do painel (Attack Protection), que o
`/auth/v1/settings` não mostra. Num pentest de 11/2026 o login do app tinha paridade e o
`recover` enumerava, com o captcha desligado. A `sonda-auth-viva.sh` lê os dois:

- `security_captcha_enabled` e o provedor, pela Management API (com `SUPABASE_ACCESS_TOKEN`).
  A resposta traz `security_captcha_secret`: a sonda nunca o imprime, e você também não.
- A paridade do `recover`, só com `RECOVER_EMAIL_TESTE` (conta de teste do próprio time, que
  recebe o e-mail de redefinição) e um endereço `.invalid`: dois POST, status e corpo
  comparados. É a única exceção da política de alvo para produção própria
  ([08-perimetro-dinamico.md](08-perimetro-dinamico.md)); em alvo de cliente, nunca.

## Armadilhas

| Sintoma | Causa real |
|---|---|
| Fatura de LLM explodiu sem pico de usuários | Uma conta em loop. `max_tokens` ausente e zero quota por usuário |
| Webhook parou depois de um deploy comum | Deploy sem `config.toml` resetou `verify_jwt=true`. A exceção só existia no dashboard |
| Rate limit conta errado em processamento de lote | `now()` é constante na transação. Use `clock_timestamp()` |
| Segredo de webhook aceito e mesmo assim invadido | Comparação com `===` vaza tempo; ou o segredo estava na query string e vazou no log do proxy |
| Job agendado parou de rodar e ninguém viu | Autenticava com anon key e a policy mudou. Cron precisa de segredo próprio e de alerta (pilar 06) |
| Base de e-mails da empresa apareceu numa lista de phishing | Enumeração no login ou no cadastro. Ninguém precisou de senha nenhuma |
| Limite por IP configurado e o ataque passou | Botnet: um IP por tentativa. Sem contagem por identidade, o limite nunca estoura |
| "É interno, não precisa de limite" | Interno é onde estão os tokens válidos. Limite protege de conta comprometida, não de estranho |
| Limite existe mas ninguém sabe quando bate | `429` sem log. Estourar limite é evento de segurança, não ruído |
