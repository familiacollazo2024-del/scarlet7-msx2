# Scarlet 7 do Sharp X1 — decodificador da fita e extrator de arte

Ferramentas para ler a fita (`.tap`) da versão de Sharp X1 de
*Scarlet 7 — The Mightiest Women* e despejar a arte como referência
para o port de MSX2 que está na pasta acima.

**Isto é material de referência, não um conversor.** Veja
["Por que não dá para converter"](#por-que-não-dá-para-converter).

---

## Uso

```
python x1tape.py  Scarlet7.tap  out/files      # fita  -> arquivos
python x1art.py   out/files     out/art        # arquivos -> PNG
```

As folhas de referência:

```
python retratos.py out/files/seg5.bin out/art/naves.png    --de 4c00 --ate 6400
python retratos.py out/files/seg5.bin out/art/cockpits.png --de 6400 --ate 7700
python retratos.py out/files/seg5.bin out/art/retratos.png --de 7700 --ate 8a00
```

As três faixas são contíguas e não se sobrepõem, e **cobrem toda a arte
do jogo** — nove painéis ao todo, sem repetir nenhum.

O que fica fora delas não é desenho. Varri o resto inteiro — `seg0`,
`seg1`, `seg2`, `seg3` por completo, `seg4`, e o `seg5` depois de
`0x8A00` — e não há painel nenhum. A única faixa restante com alguma
estrutura visual é `seg5` `0x3800`–`0x4C00`, despejada em `resto.png`
para poder ser conferida: metade são tabelas que viram ruído em
qualquer largura, e a outra metade é uma máscara de preenchimento
(bytes `FF 00` alternados) que a 144 px parece um tabuleiro.

`--de` e `--ate` recortam por endereço, em hexa. Cada folha escreve o
índice ao lado, com o nome do próprio PNG (`retratos.txt`, `naves.txt`):
um nome fixo fazia a segunda execução apagar o índice da primeira.

Para ajustar a largura de um bloco à mão, quando a imagem "escorrega":

```
python x1art.py out/files/seg5.bin saida.png --at 7800 --stride 18
```

Só precisa de Python 3. Sem dependências — o PNG é escrito à mão com o
`zlib` da biblioteca padrão.

---

## O formato da fita

O `.tap` **não é imagem de disco**. É o sinal de áudio da fita, uma
amostra por bit, e foi preciso demodulá-lo. Nada disto estava
documentado em lugar nenhum que eu tivesse; tudo abaixo foi medido
nesta fita.

### Arquivo

| trecho | conteúdo |
|---|---|
| `0x00` | marca `TAPE` |
| `0x04` | nome, em ASCII, com preenchimento |
| `0x1C` | taxa de amostragem, 32 bits little-endian |
| `0x20` | total de amostras, 32 bits little-endian |
| `0x100` | o fluxo de amostras, MSB primeiro |

### Modulação — CMT da Sharp, **um ciclo por bit**

Esta é a parte que engana. O esquema do MSX usa duração fixa por bit
(um ciclo de 1200 Hz **ou** dois de 2400 Hz, ambos do mesmo tamanho).
O da Sharp **não**: é um ciclo por bit, e os bits têm durações
diferentes.

| símbolo | meio-ciclos | bit |
|---|---|---|
| ciclo curto | 2 × 1 amostra | `0` |
| ciclo longo | 2 × 2 amostras | `1` |

Medir isto é fácil depois de saber onde olhar: as corridas de
meio-ciclos de mesma largura são **sempre pares**, nunca múltiplos de
quatro. Múltiplos de quatro significariam dois ciclos por bit; pares
significam um.

### Enquadramento — 9 bits por byte

8 bits de dados, **MSB primeiro**, mais um bit de **stop em 1**.
Não há bit de start.

### Sincronismo

Cada gravação é: leader de ~1000 bits `1`, depois **40 bits `0`**,
depois **exatamente 42 bits `1`**, e o primeiro byte começa aí.

> **A armadilha.** Não procure onde a corrida de uns termina. Se o
> primeiro byte do bloco começar com bits `1` — `0xC3`, um `JP`, é o
> caso mais comum — esses bits se fundem com o sincronismo e a corrida
> parece ter 44 bits em vez de 42. Quem procura o fim da corrida come
> os dois primeiros bits do dado e desalinha o bloco inteiro.
> Conte 42 a partir do fim dos zeros.
>
> Enquadrar o próprio sincronismo, em vez de pulá-lo, produz sempre o
> mesmo falso cabeçalho `1F FF FF FF FF`. Ele não existe no formato.

Dois blocos desta fita foram gravados **sem** o sincronismo — a
gravação começa no meio do fluxo. Para esses o decodificador cai numa
busca pela fase que produz menos violações do bit de stop.

---

## O que a fita tem

Sete gravações, seis com conteúdo:

| bloco | bytes | o que é |
|---|---:|---|
| `seg0` | 5 267 | cabeçalho do X1 (`01` + nome `SCARLET7`) e a tabela de recordes |
| `seg1` | 9 505 | carregador — S P - D O S 0.85, SOFT PRO CORP, 1984/10/11 |
| `seg2` | 7 457 | stub "A MOMENT PLEASE" |
| `seg3` | 49 217 | jogo, parte 1 |
| `seg4` | 7 347 | stub, igual ao `seg2` |
| `seg5` | 44 214 | jogo, parte 2 |

Todos decodificam com **um** escorregão de stop bit, exceto o `seg0`,
que tem 18 e um meio-ciclo órfão — um defeito real da fita, não do
decodificador.

Nas duas partes grandes o código Z80 ocupa a primeira metade e os
dados a segunda: cerca de **48 KB de gráficos no jogo inteiro**,
somando os três planos.

---

## A arte

**Não é PCG, e não é sprite de hardware** — o X1 não tem sprite nenhum.
São blocos retangulares de bitmap, um bit por pixel por plano,
desenhados por software na VRAM gráfica.

Como se sabe:

- renderizada como folha de caracteres 8×8, a região de dados não
  mostra glifo nenhum, só ruído: não há estrutura de tile;
- com o passo de linha certo (144 px em alguns blocos, 288 em outros),
  a arte aparece inteira, em painéis emoldurados;
- o código escreve em `0x3000`–`0x37FF` (VRAM de texto), no CRTC
  (`0x1800`), no PSG (`0x1B00`/`0x1C00`) e na paleta (`0x1000`) — mas
  a VRAM gráfica é endereçada por ponteiro, não por constante.

### Só existe um plano

Cada PNG mostra um plano — e **esse é o único que existe**. Procurei os
outros dois e eles não estão na fita. Dois testes, independentes:

- **correlação cruzada** do bloco dos retratos (`seg5` @`0x7800`) contra
  todos os seis arquivos, byte a byte: o melhor casamento foi 64% dos
  bits, contra ~52% esperado por acaso. Planos diferentes da mesma
  figura compartilham os contornos e casariam bem acima disso;
- **autocorrelação em lags grandes** dentro das duas regiões de arte,
  procurando a mesma figura repetida: o maior pico ficou a 1,6 desvios
  da média no `seg5` e 3,8 no `seg3`, sem estrutura nenhuma. Três cópias
  da mesma imagem dariam um pico limpo no tamanho dela.

**A arte é de 1 bit.** As 8 cores do X1 saem na hora de desenhar: o
mesmo bitmap escrito em um, dois ou três planos dá uma das oito cores.
Por isso todo o sombreado é hachura — quando se tem um bit só, dithering
é o único jeito de ter tom.

Isso simplifica a sua vida: não há cor para traduzir, e o que você tem
em mãos é um estêncil limpo. E reforça o veredito abaixo — a hachura
existe *porque* a origem era de 1 bit, e no SCREEN 5 ela não deve ser
copiada, deve ser substituída por sombreado de verdade.

---

## Por que não dá para converter

O port de MSX2 usa **SCREEN 5 (GRAPHIC 4)**, 256×192, duas páginas,
scroll por R#18/R#23, blits por comando do VDP, sprites 16×16 no modo 2.
Contra isso:

**A cor é o problema fácil.** 8 cores digitais do X1 cabem folgadas nas
16 entre 512 do V9938. Sobram oito.

**O pixel do X1 é estreito.** A 640×200 numa tela 4:3, cada pixel tem
cerca de 40% da largura de um pixel do SCREEN 5. Para a forma não
distorcer, a arte precisa ser espremida **2,5:1 na horizontal**. O
SCREEN 7 (512×212) seria bem mais gentil — 5:4 — mas custa 54 KB por
tela e estica os sprites.

**A arte é contorno de um pixel.** Espremer 2,5:1 um traço de um pixel
não o afina: ele some, e de forma irregular.

**O dithering é metade da arte.** Todo o sombreado dos retratos é
hachura, e padrão de dithering não sobrevive a redimensionamento não
inteiro — vira moiré. E ele só existe porque o X1 tinha 8 cores.

**O caminho fácil está fechado.** Se a arte fosse PCG, a conversão
seria quase mecânica: PCG são caracteres 8×8 em três planos,
estruturalmente quase iguais aos padrões do MSX2. Não é o caso.

### O que fazer com ela, então

Usar como **modelo para redesenhar**. E não é consolo: no SCREEN 5, com
16 cores escolhidas entre 512, um retrato redesenhado com sombreado de
verdade fica melhor que o original hachurado do X1. O que a versão X1
dá de valioso é o desenho — a pose, a silhueta, a composição dos
painéis — que é justamente a parte que sobrevive ao redesenho e a parte
que dá trabalho inventar.

---

## Onde está cada coisa no `seg5`

Toda a arte do jogo está no `seg5`, em painéis de **144 px** (18 bytes
por linha), empilhados e separados por uma linha de tinta cheia **ou**
por uma faixa de linhas vazias. Os painéis são imagens independentes,
guardadas em sequência — não são fatias de uma imagem maior.

| faixa | conteúdo |
|---|---|
| `0x3800`–`0x4C00` | tabelas e uma máscara `FF 00`; não é desenho |
| `0x4C00`–`0x6400` | **naves e mechas** — 4 painéis, contorno puro |
| `0x6400`–`0x7700` | **cockpits** — 2 painéis, hachurados |
| `0x7700`–`0x8A00` | **retratos** — 3 painéis, hachurados |
| `0x8E00` em diante | não é imagem |

O `seg3` não tem retrato nenhum — varri a região de dados inteira.

### Como os painéis são achados

O separador entre painéis vem de duas formas, e é preciso aceitar as
duas:

- um **fio horizontal** cruzando o painel. Aqui mora a armadilha: um
  fio de 1 px atravessando 144 px tem só ~12% de tinta na linha, então
  medir "fração de tinta" não o encontra — foi o que me fez perder as
  naves na primeira tentativa, enquanto os retratos saíam certos. O que
  o identifica é a maior **sequência contígua** de pixels acesos;
- uma **faixa de linhas vazias**, de 4 linhas para cima. O mínimo
  importa: nos desenhos de nave, que são linha fina sobre preto,
  linhas quase vazias aparecem dentro da própria figura, e aceitar uma
  só parte o desenho ao meio.

> **A fase das linhas.** O corte depende de onde a grade de linhas
> começa. `--de` recua a varredura, mas sempre caindo na mesma fase do
> `ANCHOR` (`0x6400`) — a função `snap`. Começar fora da fase parte o
> primeiro painel ao meio: apontar o início direto para `0x7700` fazia
> o primeiro retrato sair em dois pedaços de 44 e 36 linhas.

## Direitos

A versão MSX1 traz na própria ROM `COPYRIGHT 1986 BY TOSHIBA EMI & SOFT PRO`,
e o carregador da fita do X1 é da Soft Pro Corp. A arte é de terceiros e **não entra em
repositório nenhum**: o que se publica são estas ferramentas, e quem
tiver a fita gera as referências na própria máquina. A saída em
`out/` existe só na sua máquina — mantenha-a fora de qualquer commit.
