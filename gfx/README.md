# gfx — inimigos do port MSX2

Troca a arte do inimigo "bolha" e da a ele **varios tipos**, por patch binario
na ROM. Nenhum arquivo do seu projeto e alterado.

```
python gfx/patch.py                        -> "Scarlet 7 (MSX2) - tipos.rom"
python gfx/patch.py --inplace              -> grava na ROM (faz .rom.bak antes)
python gfx/patch.py entrada.rom saida.rom  -> encadeia depois de make_msx2.py
```

**Depois de reconstruir a ROM, aplique este patch de novo.** `make_msx2.py`
reescreve os bancos do jogo a partir da ROM MSX1 original e leva junto os
buracos livres que o patch usa:

```
python tools/make_msx2.py
python gfx/patch.py "work/scarlet7_msx2.rom" "Scarlet 7 (MSX2) - tipos.rom"
```

Para mudar um desenho, edite a arte ASCII em `gfx/designs.py` e rode de novo.
`FORMACAO` diz qual criatura sai em cada uma das 8 formacoes de ataque.

---

## 1. Quem e esse inimigo

Lido do codigo em `src/scarlet7.asm`, nao adivinhado, e conferido rodando o
jogo no openMSX.

`OBJ_HANDLERS[2] = L5CCC` (`0x5CCC`). A maquina de estados usa tres padroes:

| estado (`ix+4`) | padrao | endereco | o que faz |
|---|---|---|---|
| 0 / 1 | `#0` | `0x9880` | nasce, anda 4 px/quadro em X |
| 2 | `#0` ↔ `#7` | `0x9880` / `0x9960` | alterna pelo bit 0 de `ix+3` — **o pulso** |
| 3 | `#1` | `0x98A0` | abre e atira (dispara no quadro `0x37`), ate `0x4C` |

O estado 3 dura 46 quadros contra 12 do pulso: **o quadro de ataque e o que
mais aparece na tela** e merece o melhor desenho.

As unicas quatro referencias a `0x9880` / `0x9960` / `0x98A0` na ROM inteira
sao os sitios que este patch reescreve. Por isso os tres padroes podem ser
trocados sem efeito colateral.

## 2. Como os tipos entram

A struct de objeto tem 10 bytes (`add ix,#000A`) e este tipo so escreve
`ix+0..6` e `ix+9`: **`ix+7` esta livre**. O patch guarda ali um indice de
tipo e troca os tres `ld hl,D98xx` por uma consulta a `PTAB`, uma tabela de
tres ponteiros por tipo. O comportamento nao muda em nada.

O tipo vem da formacao: `S5BCB` sorteia `RANDOM and #07`, e `FTYPE[formacao]`
diz qual criatura sai. Assim uma leva inteira e da mesma especie.

### Os cinco sitios reescritos

| endereco | bytes antes | vira |
|---|---|---|
| `0x5BD6` | `87 06 00 4F` | `call SAVETYPE` + nop |
| `0x5C22` | `21 80 98` | `call SPAWNPAT` (grava `ix+7` e devolve o quadro A) |
| `0x5D20` | 13 bytes do pulso | `call PULSE` + 10 nops |
| `0x5D4A` | `21 A0 98` | `call PATC` |
| `0x5156` | `DD 36 00 02 C9` | `call MAKE2` + ret |

`patch.py` confere byte a byte que encontrou exatamente o codigo esperado
antes de escrever qualquer coisa.

`0x5156` e um segundo lugar que converte um objeto em tipo 2 (na fase 3, se
`(#E103) == 3`). Ele tambem passa a definir `ix+7`. Alem disso `PATF` faz
`cp NT` e cai no tipo 0 se o valor nao for valido, entao nenhum lixo em
`ix+7` consegue ler fora da tabela.

### Registradores

`DE` carrega o destino em VRAM nos tres sitios de padrao e **nao pode ser
tocado** — por isso todas as contas usam `BC`. `A`, `BC` e `HL` estao mortos
nos cinco sitios.

`TYPELAT` e um byte de RAM em `0xE42C`: as variaveis do jogo acabam em
`0xE42B` e a pilha fica muito acima. Comeca com lixo, mas `PATF` filtra.

## 3. Onde coube

A ROM de 64 KB usa o mapeador **ASCII16**: bancos 0-1 sao o jogo em
`0x4000-0xBFFF` (arquivo `0x0000-0x7FFF`), banco 2 e o engine e banco 3 e
`FF`. Os bancos 2 e 3 **nao servem**: o jogo nunca os deixa visiveis.

Dentro dos bancos do jogo sobram 449 bytes, em tres buracos:

| endereco | bytes | uso |
|---|---|---|
| `0xB6D9` | 264 | codigo (82) + `FTYPE` (8) + `PTAB` (24) + 4 padroes |
| `0x9FA0` | 96 | 3 padroes |
| `0xA789` | 87 | 2 padroes |

O tipo 0 nao gasta nada: seus ponteiros apontam para os tres padroes
originais do banco. Sobram 9 padroes = **3 criaturas novas, teto do patch**.
`patch.py` recusa mais de 4 tipos e confere que os tres buracos estao mesmo
zerados antes de escrever.

## 4. Como isto foi conferido

Rodando no openMSX (`-machine C-BIOS_MSX2`), com breakpoint em `0x5D53`
lendo a VRAM logo apos o `LDIRVM`:

```
apos LDIRVM de=1920 vram=80c0e1f3fb7f7871   <- ARRAIA, quadro de ataque
```

Os 12 quadros (4 tipos x 3) foram vistos vivos na VRAM. Captura de tela de
cada tipo no estado de ataque, com formacao forcada.

**Cuidado com o metodo:** despejar a VRAM em instantes fixos nao prova nada.
Por doze amostras seguidas o quadro de ataque nao apareceu e cheguei a achar
que o patch estava quebrado — era so azar na amostragem. O breakpoint logo
depois do `LDIRVM` e que resolveu.

## 5. Armadilhas ja pagas

- **`.tap` do X1 nao serve de atalho.** A arte do Sharp X1 e de 1 bit, pixel
  de ~40% da largura do pixel de 256 px, e nao e PCG. Serve de modelo para
  redesenhar, nao de fonte para converter. Ver `x1-ref/README.md`.
- **Dithering em sprite 16x16 vira ruido** sobre fundo que rola. Silhueta
  solida com um vazio grande (olho, boca) le muito melhor.
- **O pulso precisa mudar de silhueta, nao so de tamanho.** Os dois padroes
  originais diferem por 2 px de altura e nao se ve nada em movimento.
- **Layout do padrao no MSX:** 32 bytes = 16 da metade **esquerda**, depois
  16 da direita. Nao e linha a linha de 16 px.
- **openMSX: a maquina `msx2` nao existe** nesta instalacao. Usar
  `-machine C-BIOS_MSX2`.

## 6. Cor por linha (em `msx2/engine.asm`)

O sprite mode 2 do V9938 da **16 cores por sprite, uma por linha**, de graca:
a tabela de cor em `#1C00` ja tem 16 bytes por slot. O engine escrevia a
mesma cor 16 vezes. Agora escreve a cor nas 12 primeiras linhas e a **gemea
mais escura** nas 4 ultimas, pela tabela `CDARK` no fim do engine.

Vale para **todos** os sprites do jogo, inclusive a nave, e nao quebra
nenhuma combinacao do editor de personagem.

Detalhes que importam:

- **`CCACHE` guarda `cor | early clock`** (`EM` faz `and #0F` / `or b`, com
  `b = #80` no caminho EC). O bit 7 tem de sobreviver, por isso o codigo faz
  `and #80` e `or (hl)` em vez de usar o byte cru.
- **As mascaras pretas (slots 0..17) nao passam por aqui.** Sao pintadas uma
  unica vez em `AC_5`, na ativacao, com `#01`/`#81`. A fila `BS_CQ` so recebe
  slots a partir de `NMASK`. Conferido: apos a mudanca os 18 slots continuam
  com os 16 bytes iguais.
- **Sprites partidos por uma faixa de scroll continuam chapados.** O caminho
  do `CCUT` zera metade das linhas e nao coube a rampa nos bytes que
  sobravam. E uma diferenca de 4 linhas, e so enquanto o sprite cruza a
  divisa.
- **Custo medido no papel:** +63 T-states por slot cuja cor mudou no quadro.
  No pior caso (14 slots de jogo) sao 882 T de 59 659 num quadro de 60 Hz —
  **1,5%**. Nao medi a taxa de quadros real.
- **O limite de espaco e duro.** O engine tem de acabar antes de `#CE00`
  (ali comeca `VECT`, a tabela de vetores do IM2, que precisa estar alinhada
  em pagina). Antes da mudanca acabava em `#CDCC`: **52 bytes de folga**.
  Depois acaba em `#CDF0` — sobraram 16.
- **Por isso nao ha realce no topo.** Uma segunda tabela `CLITE` mais o
  codigo para emiti-la dariam ~30 bytes e nao cabem. Para ter realce seria
  preciso liberar espaco no engine ou mover `VECT`.

## 7. O que ainda nao foi feito

- **A nave do jogador.** Os slots 0 e 1 da VRAM nao casam com nenhum dos 56
  padroes da ROM, nem com o OR de dois, nem estao contidos em nenhum: a nave
  e montada em tempo de execucao a partir das pecas do editor. Troca-la
  significa mexer no gerador.
- **Fases 2 em diante.** So a fase 1 foi observada; dos 56 padroes do banco,
  so 6 estavam em uso (`#0`, `#1`, `#2`, `#7`, `#10`, `#31`).
- **Realce no topo do sprite**, alem da sombra: faltam ~14 bytes no engine.
- **Mais de 4 tipos** exigiria por os padroes no banco 2 e manda-los para a
  RAM no boot, pelo `install.asm` — ou seja, reconstruir a ROM pelo
  `make_msx2.py` em vez de aplicar um patch binario.
