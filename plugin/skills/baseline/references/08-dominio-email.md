# 08 · Domínio, e-mail e painel de hospedagem

Parte do pilar 08 (perímetro) que não passa pelo app: o que o DNS público diz do domínio, quem
pode mandar e-mail em nome dele, que CA pode emitir certificado para ele e quem cuida do painel
da hospedagem. O app pode estar todo certo e o domínio deixar qualquer um mandar e-mail como
`financeiro@<dominio>`, ou um `includeSubDomains` trancar o webmail no navegador por um ano.

Lido no AUDITAR, pilar 08, e no CONSTRUIR quando sobe domínio, caixa de e-mail ou painel novo.

## Contrato

- [ ] **Domínio que envia e-mail:** SPF lista só quem envia e termina em `-all`, com no máximo
      10 consultas de DNS (ver Como provar). DKIM assinando em **todo** remetente: caixa
      (Workspace, Microsoft 365), hospedagem e transacional. DMARC com `rua=` (para onde vão os
      relatórios), `sp=` para subdomínio e plano datado `p=none` → `quarantine` → `reject`.
- [ ] **Domínio que não envia** (o segundo domínio do painel, o domínio de campanha parado):
      `v=spf1 -all`, DMARC `p=reject` e MX nulo (`0 .`), para ninguém usar o nome dele.
- [ ] **CAA publicado com as CAs que emitem hoje** para cada host, mais `iodef`. Leia o emissor
      do certificado de cada host antes de publicar.
- [ ] **Sem registro `*` que ninguém usa.** Wildcard faz qualquer rótulo responder e deixa o
      inventário por resolução inútil.
- [ ] **HSTS `includeSubDomains` só com o inventário fechado** e TLS válido na 443 de todo
      subdomínio, painel e webmail inclusos (o header em si é do pilar 01).
- [ ] **Vencimento e trava do domínio.** Renovação automática ligada no registrador, data de
      vencimento com dono e lembrete (domínio que vence derruba site, e-mail e certificado de
      uma vez), trava de transferência ligada (registrar lock; no `.br`, o status de
      transferência), 2FA na conta do registrador e e-mail de contato que alguém lê.
- [ ] **DNSSEC onde o DNS permite:** zona assinada e DS publicado no registrador. Sem DNSSEC
      que o DNS não suporta vira exceção aceita com `revisar_em`.
- [ ] **Painel de hospedagem** (cPanel, WHM, webmail, Plesk, DirectAdmin) **tem dono
      declarado**. Em hospedagem compartilhada o dono do software é o provedor: o projeto
      responde por 2FA nas contas, pela versão conferida por ticket e por restringir as portas
      por IP onde o plano deixa. Onde não deixa, vira exceção aceita com `revisar_em`.

## Como implementar

**SPF:** um único registro TXT `v=spf1` por nome (dois registros invalidam os dois). Cada
remetente entra pelo `include:` que o próprio fornecedor documenta. Comece em `~all` só
enquanto o DMARC está em `p=none` e os relatórios ainda mostram remetente legítimo fora da
lista; com o `rua` limpo, troque para `-all`.

**DKIM:** a chave se gera no painel de cada remetente, que diz o seletor
(`<seletor>._domainkey.<dominio>`). Remetente sem DKIM só passa no DMARC pelo SPF, e o SPF
quebra em encaminhamento.

**DMARC:** `_dmarc.<dominio>` com `v=DMARC1; p=none; rua=mailto:<caixa-de-relatorio>; sp=none`
no primeiro dia, e no contrato a data de cada passo. `p=none` só monitora: falsificação passa.
O passo para `quarantine` e depois `reject` vem quando os relatórios só mostram remetentes
conhecidos alinhados.

**CAA:** um `issue` por CA que emite de fato (a borda da Vercel, do Cloudflare, o certificado
do painel da hospedagem podem ser CAs diferentes), `issuewild` se há certificado curinga, e
`iodef "mailto:<caixa>"`.

**Vencimento e trava:** no painel do registrador, ligue a renovação automática com cartão ou
forma de pagamento válida, anote a data de vencimento no contrato com um dono e um lembrete
anterior à data, ligue a trava de transferência e o 2FA da conta. O e-mail de contato do
domínio não pode ser uma caixa do próprio domínio: se o domínio cai, o aviso cai junto.

**DNSSEC:** assine a zona no provedor de DNS e publique o DS no registrador. No registro.br o
DS se informa no painel do domínio; Cloudflare e a maioria dos DNS gerenciados geram o DS para
você copiar (o Cloudflare só publica sozinho nos domínios registrados nele). Prefira o
algoritmo 13 (ECDSA P-256) quando o registrador aceitar.

**Painel:** a versão do cPanel/WHM do servidor compartilhado se pergunta ao provedor, por
ticket, e o número do ticket vai para o contrato. 2FA se liga em cada conta do painel e do
webmail. Painel que o plano não deixa restringir por IP fica como exceção com `revisar_em`.

## Como provar

Só DNS público e handshake TLS, e **só nos nomes do próprio domínio**. O `cpanel.<dominio>`
costuma resolver para o servidor compartilhado do provedor, que é terceiro: nele vale o
handshake da 443 no nome do cliente, e nada mais. Varredura das portas do painel
(2082 a 2096) fica `não aplicável (servidor do provedor)`, e a versão vira pergunta por ticket.

```bash
dig +short TXT <dominio> | grep -i 'v=spf1'          # ~all ou ?all com DMARC p=none = falsificável
dig +short TXT _dmarc.<dominio>                      # p=none = só monitora; sem rua = ninguém lê
dig +short MX <dominio>                              # "0 ." = MX nulo (domínio que não recebe)
dig +short CAA <dominio>                             # vazio = qualquer CA emite
dig +short A nao-existe-$RANDOM.<dominio>            # qualquer resposta = wildcard
dig +short TXT <seletor>._domainkey.<dominio>        # o seletor sai do e-mail real (ver Armadilhas)
dig +short DS <dominio>                              # vazio = sem DNSSEC (o DS vem do registro pai)
dig +dnssec <dominio> | grep -c RRSIG                # 0 = zona não assinada
whois <dominio> | grep -iE 'expires|expiration|status'   # vencimento e trava (campos variam por registro)
openssl s_client -connect <dominio>:443 -servername <dominio> </dev/null 2>/dev/null | openssl x509 -noout -issuer
for h in www mail webmail cpanel; do printf '%-8s ' "$h"; openssl s_client -connect "$h.<dominio>:443" -servername "$h.<dominio>" </dev/null 2>&1 | grep -m1 -E 'Verify return code|handshake failure|alert|connect:errno'; done
```

`Verify return code: 0 (ok)` em todo host da lista é a condição para `includeSubDomains`.
Código diferente de 0, `handshake failure` ou nome que não responde na 443 é o achado.

**Contar as 10 consultas do SPF.** O `dig` não soma. Cada `include:`, `a`, `mx`, `ptr`,
`exists:` e `redirect=` custa uma consulta, e os de dentro de cada `include` também contam:
abra cada um (`dig +short TXT <dominio-do-include>`) e some até o fim. Acima de 10 o SPF dá
`permerror`, e o DMARC trata como falha de SPF para todo e-mail.

## Armadilhas

| Sintoma | Causa real |
|---|---|
| "Não tem DKIM" porque `default._domainkey` não respondeu | Seletor não se enumera por DNS. A prova é o cabeçalho `DKIM-Signature: ... s=<seletor>; d=<dominio>` de um e-mail real de **cada** remetente, e o `dig` desse seletor. Seletor chutado sem resposta não prova ausência |
| Certificado parou de renovar depois do CAA | O CAA não listou a CA da borda (ou a do painel). Leia o emissor de cada host antes de publicar |
| Painel e webmail inacessíveis no navegador depois do HSTS | `includeSubDomains` com a 443 do `cpanel.`/`webmail.` falhando o handshake. O navegador recusa o host até o `max-age` vencer, e não há botão de "continuar mesmo assim" |
| Headers e WAF certos e o e-mail continua falsificável | A borda da Vercel e do Cloudflare cobre `www` e apex. MX, SPF e DMARC são DNS, e o host de e-mail está em outra máquina |
| Inventário de subdomínios com centenas de nomes que respondem | Registro `*` apontando para a borda: todo rótulo responde (`DEPLOYMENT_NOT_FOUND` na Vercel). Apague o wildcard que ninguém usa |
| SPF "certo" e e-mail legítimo caindo no spam | Mais de 10 consultas (`permerror`), dois registros `v=spf1` ou remetente novo fora do `include` |
| Domínio venceu e site, e-mail e certificado caíram juntos | Renovação manual sem dono nem lembrete, ou cartão vencido no registrador, ou aviso indo para uma caixa do próprio domínio |
| Domínio transferido sem o dono saber | Trava de transferência desligada e conta do registrador sem 2FA |
| Domínio inteiro parou de resolver (`SERVFAIL`) depois de trocar de provedor de DNS | DS antigo ainda publicado no registrador e a zona nova sem a chave correspondente. Remova o DS no registrador **antes** da troca, espere o TTL do DS expirar (`dig DS <dominio>`, costuma levar 24 a 48 horas), troque os servidores de nomes e só então assine a zona nova e publique o DS novo |
| `dig +dnssec` mostra `RRSIG` mas o DS está vazio | Zona assinada sem DS no registrador: o resolvedor não tem cadeia de confiança e a assinatura não protege nada. Publique o DS |
| DMARC em `p=none` há um ano | Sem data no contrato, o passo para `quarantine` nunca vem. Cada passo tem data e dono |

Fontes: RFC 7208 (SPF, §4.5 registro duplicado e §4.6.4 limite de 10 consultas, ambos `permerror`), RFC 7489 (DMARC, §6.3 `rua` e `sp`), RFC 7505 (MX nulo, §3) e RFC 8659 (CAA, §4.4 `iodef`), lidas no rfc-editor.org em 27/11/2026. DNSSEC: RFC 4033 (§3 e §4, o que a assinatura garante e o que não garante; o DS liga a zona filha à cadeia da zona pai), lida em datatracker.ietf.org em 28/11/2026, e a documentação de DNSSEC do Cloudflare (DS gerado para copiar no registrador; remover o DS e esperar o TTL antes de trocar os servidores de nomes), lida em developers.cloudflare.com em 28/11/2026.
