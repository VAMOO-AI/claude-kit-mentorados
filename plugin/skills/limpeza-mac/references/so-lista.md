# limpeza-mac: o que o inventário só lista

Lido no passo 1, antes de mostrar o plano à pessoa. Nada daqui sai pelos scripts.

## Snapshots locais do Time Machine (`snapshots.txt`)

Um "Dados do Sistema" enorme nos Ajustes costuma ser snapshot local: o Time Machine guarda um
por hora enquanto o disco de backup está longe, e o macOS só apaga quando o espaço aperta de
verdade. O `du` não enxerga esse espaço, então ele não aparece em poço nenhum.

Apagar pede `sudo`. Mostre quantos são e entregue à pessoa o comando para o terminal dela:

```bash
sudo tmutil deletelocalsnapshots /     # todos os snapshots locais do disco de dados
```

Snapshot é ponto de restauração: diga isso antes. Se o Time Machine estiver ligado num disco
externo que ela conecta com frequência, os backups de lá continuam valendo.

## Instaladores velhos em Downloads (`instaladores.tsv`)

`.dmg`, `.pkg`, `.iso` e `.xip` com mais de `INSTALADOR_DIAS` dias (padrão 14), até 3 níveis
dentro de `~/Downloads`. Downloads é da pessoa e está nas Regras duras: mostre a lista com
tamanho e idade, e só com o OK dela, arquivo por arquivo, mande para a Lixeira (`rm` nunca):

```bash
/usr/bin/trash "<arquivo>"   # macOS 15 ou mais novo
```

No macOS mais velho, sem `/usr/bin/trash`, ela arrasta no Finder.
