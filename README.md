# Scarlet 7 MSX2 — scroll horizontal suave

Um port de **Scarlet 7 — The Mightiest Women** (MSX1, 1986) para MSX2, que
troca o scroll de 8 pixels do original por um scroll de 1 pixel usando o
`R#18` do V9938, sem tocar na lógica do jogo.

O jogo roda igual. O que muda é que o chão, as árvores e as montanhas andam
em três velocidades e em passos de um pixel, com um laço de controle que
sincroniza a câmera com o ritmo do jogo quadro a quadro.

## Este repositório não contém o jogo

**Scarlet 7 é `COPYRIGHT 1986 BY TOSHIBA EMI & SOFT PRO`** — a string está
dentro da própria ROM. Nada aqui carrega o código, os dados ou a imagem do
jogo: nem a ROM, nem a ROM convertida, nem a desmontagem, nem capturas de
tela. Para construir, você precisa do seu próprio dump.

O que está aqui é o motor de scroll, as ferramentas e as anotações — tudo
escrito do zero.

## Construir

Precisa de Python 3 e do [pasmo](https://pasmo.speccy.org/). O build procura
o pasmo na variavel `PASMO`, no `PATH` e em `./pasmo-0.5.5/`, nessa ordem.

```
cp "a sua copia.rom" "Scarlet 7.rom"
python tools/make_msx2.py
```

Sai em `work/scarlet7_msx2.rom`: 64 KB, mapeador ASCII16. Bancos 0-1 são o
jogo convertido, o banco 2 é o instalador que copia o motor para a RAM.

Para os quatro tipos de inimigo redesenhados, por cima do build:

```
python gfx/patch.py "work/scarlet7_msx2.rom" saida.rom
```

## O que tem em cada pasta

| | |
|---|---|
| `msx2/engine.asm` | o motor: 3,5 KB de Z80 que rodam da RAM em `#C000` |
| `msx2/install.asm` | o banco 2: copia o motor para a RAM no boot |
| `msx2/bios_calls.txt` | os 364 lugares onde o jogo chama a VRAM pelo BIOS |
| `tools/make_msx2.py` | aplica os patches na sua ROM e monta a de 64 KB |
| `tools/disasm.py`, `hints.txt` | desmonta a sua ROM, se você quiser a sua |
| `tools/bios_calls.py` | regenera `bios_calls.txt` a partir dessa desmontagem |
| `gfx/` | os quatro inimigos redesenhados e o patch binário que os instala |
| `x1-ref/` | lê a fita da versão Sharp X1, usada só como referência de arte |
| `MSX2_SMOOTH_HSCROLL.md` | **o documento**: a geometria, as medições, os erros |
| `hscroll.asm` | implementação de referência do scroll, genérica |

## Como ele funciona, em cinco linhas

O `R#18` do V9938 desloca a tela inteira em até 7 pixels. Uma interrupção de
linha por faixa dá a cada camada o seu próprio deslocamento, e dezoito
sprites pretos escondem os 8 pixels de emenda nas duas bordas. O jogo
continua produzindo os seus passos de 8 pixels; o motor os espaça no tempo e
interpola entre eles com um laço PI, travando a velocidade num número inteiro
de pixels por quadro sempre que ela já estiver perto de um.

Tudo isso está medido, com os números e com o que se provou errado, em
[`MSX2_SMOOTH_HSCROLL.md`](MSX2_SMOOTH_HSCROLL.md).

## Licença

MIT, para o que é original aqui — veja [LICENSE](LICENSE). Não cobre, e este
repositório não distribui, o jogo original nem nada derivado dele.
