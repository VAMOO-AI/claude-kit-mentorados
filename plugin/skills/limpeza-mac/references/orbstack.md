# limpeza-mac: OrbStack

Lido no passo 4.

## App em uso: imagem sem container e volume solto

Costuma ser o maior poço de quem testa com banco em container. `docker rm -f` apaga o container
e deixa o volume anônimo dele no disco, até no que subiu com `--rm`: só o `-v` leva os dois. Meça
primeiro, sem apagar nada:

```bash
docker system df                         # RECLAIMABLE: quanto sai de cada tipo
docker ps -a --format '{{.Image}}  {{.Names}}  {{.Status}}'
docker volume ls -qf dangling=true       # volume sem container nenhum, nem parado
```

- **Imagem sem container** só custa baixar de novo. Com o OK da pessoa: `docker image prune -a`.
- **Volume solto pode ser dado.** Nome de 64 caracteres hexadecimais é volume anônimo, de container
  que já não existe. Volume com nome é de projeto parado: fica, e quem decide é a pessoa.

Mostre à pessoa quantos anônimos são e de quando (`docker volume inspect -f '{{.CreatedAt}}'
<volume>`), e olhe dentro do que ela não reconhecer. Com o OK dela, apague pela lista conferida:

```bash
docker volume ls -qf dangling=true | grep -E '^[0-9a-f]{64}$' > <ledger>/volumes.txt
```

```bash
xargs docker volume rm < <ledger>/volumes.txt
```

Nada de `docker volume prune -a`, que leva os volumes com nome, nem de `docker system prune
--volumes`, que antes apaga os containers parados e solta os volumes deles.

O espaço volta na hora, sem `orb stop` e com os outros containers no ar (medido em 25/12/2026: 16
imagens e 91 volumes, 21 GB). Daqui para a frente, container temporário sai com
`docker rm -fv <nome>`.

## App desinstalado: remoção completa

Só com o app já desinstalado e com o OK da pessoa:

```bash
rm -rf ~/Library/Group\ Containers/*.dev.orbstack ~/.orbstack
chmod u+w ~/OrbStack && rm -rf ~/OrbStack        # ponto de montagem, read-only
sed -i '' '/\.orbstack\/shell\/init.zsh/d' ~/.zprofile
```

Os links `docker`, `docker-compose`, `docker-credential-osxkeychain`, `kubectl`, `orb` e
`orbctl` em `/usr/local/bin` são do root e ficam quebrados. Entregue à pessoa o comando
pronto para ela rodar com sudo no terminal dela:
`sudo rm -f /usr/local/bin/{docker,docker-compose,docker-credential-osxkeychain,kubectl,orb,orbctl}`.
