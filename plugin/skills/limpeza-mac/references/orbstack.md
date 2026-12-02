# limpeza-mac: OrbStack

Lido no passo 4.

Com o app instalado, `orb stop` encolhe o disco esparso. Containers removidos não devolvem
espaço antes disso. Para a remoção completa, com o app já desinstalado e com o OK da pessoa:

```bash
rm -rf ~/Library/Group\ Containers/*.dev.orbstack ~/.orbstack
chmod u+w ~/OrbStack && rm -rf ~/OrbStack        # ponto de montagem, read-only
sed -i '' '/\.orbstack\/shell\/init.zsh/d' ~/.zprofile
```

Os links `docker`, `docker-compose`, `docker-credential-osxkeychain`, `kubectl`, `orb` e
`orbctl` em `/usr/local/bin` são do root e ficam quebrados. Entregue à pessoa o comando
pronto para ela rodar com sudo no terminal dela:
`sudo rm -f /usr/local/bin/{docker,docker-compose,docker-credential-osxkeychain,kubectl,orb,orbctl}`.
