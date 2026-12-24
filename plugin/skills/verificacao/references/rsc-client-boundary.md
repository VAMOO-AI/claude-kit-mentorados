# Fronteira Server → Client: o erro que só aparece em produção

Lido a partir do caso "erro de prod mascarado" da `verificacao`.

Página do App Router que passa função, callback ou componente (`icon={Users}`) de Server Component
para Client Component quebra só no runtime RSC de verdade, com `Functions cannot be passed
directly to Client Components`. Em produção a mensagem vem mascarada ("An error occurred in the
Server Components render", `digest` constante, 500/503). Digest que se repete aponta erro no
caminho do código, não banco sob carga.

**A armadilha:** teste de render em vitest/jsdom não tem fronteira RSC e passa verde. Ele não prova
que a página funciona.

## Conserto, o que couber

1. Tire o `"use client"` do componente de apresentação que não usa hook, handler nem API do navegador.
2. Passe o elemento pronto, `icon={<Users className="h-4 w-4" />}`, com a prop tipada `React.ReactNode`.
3. Suba a fronteira: a função passa a nascer dentro de um Client Component.

## Prova

- Primeiro o erro real: o digest nos logs da Vercel ou no Sentry, ou a mensagem colada pela pessoa.
- Reproduza com `next dev` ou `next build` numa página Server Component estática com o mesmo padrão:
  com o bug, 500 e essa mensagem exata; depois do conserto, 200. App com login: ponha a página de
  teste numa rota de topo, libere-a no middleware só durante o teste e reverta antes do commit.
- Trave a regressão pelo código-fonte, já que o teste de render não vê a fronteira: um teste que
  afirma que o componente que recebe o ícone não começa com `"use client"`.
