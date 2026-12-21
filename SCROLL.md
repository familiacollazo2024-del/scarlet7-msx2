# O scroll deste port, e o que foi medido

Como `msx2/engine.asm` faz o chão andar um pixel por vez num MSX2 de série, e
o que cada decisão custou — com os números, e com o que se provou errado pelo
caminho.

## A geometria, em poucas linhas

O jogo original rola o cenário em passos de 8 pixels, reescrevendo colunas de
caracteres. O motor não mexe nisso: ele intercepta o passo e o **espaça no
tempo**, desenhando os pixels intermediários com o `R#18` do V9938, que
desloca a tela inteira em até 7 pixels.

- **Quatro camadas**, cada uma com a sua velocidade: céu (parado), montanhas,
  árvores e chão. Uma **interrupção de linha** por camada reescreve o `R#18`
  na emenda, então cada faixa da tela recebe o seu próprio deslocamento.
- **Dezoito sprites pretos** — nove faixas, borda esquerda e direita — cobrem
  os 8 pixels de cada lado onde as camadas, deslocadas de forma diferente,
  deixariam a emenda à mostra. O da esquerda usa *early clock*.
- **`q` é a fase**, em ponto fixo 8.8, de −7,0 a +8,0 pixels. Todo quadro `q`
  avança `VE`; quando o jogo entrega um passo, `q` cai 8 e a tabela de nomes
  anda uma coluna no sentido contrário.
- **Um laço PI** ajusta `VE` a cada passo, para que a câmera siga o ritmo do
  jogo sem acelerar e desacelerar — o laço principal do jogo leva de 1,9 a
  3,6 quadros por volta, nunca 60 Hz certinho.
- O motor roda da **RAM**, em `#C000`, e termina em `#CDFD`: sobram 3 bytes
  antes de `#CE00`, onde começa a tabela de vetores do modo IM 2.

O resto deste documento é medição: cada seção diz o que foi testado, com que
método, o que saiu e, quando foi o caso, em que eu tinha errado.

---

## O ganho do laço PI, e o que ele custa (medido)

`DOCOMMIT` roda um PI sobre o `q` encontrado quando o passo chega. O termo
proporcional era `e / 16`. **Agora é `e / 32`**, e a razão está medida.

### O problema

O laço principal do jogo **nunca roda a 60 Hz**. Medido com breakpoint em
`0x554D` (fim da volta), correlacionando com os objetos ativos em `#E14A`:

| objetos na tela | período do laço |
|---|---|
| 0 | 2,14 quadros |
| 6 | 1,90 |
| 7 | 3,22 |
| 11 | **3,35** |

Como `PERIOD` pede um passo a cada 2,668 quadros, com uma formação na tela o
jogo está sempre atrasado e a velocidade de câmera cai. Com o ganho antigo o
PI perseguia essa variação e **o chão visivelmente acelerava e freava**.

### A medida

600 quadros da fase 1, lendo `QG`, `VE` e `QTAB+3` a cada VBlank:

| | VE média | amplitude | desvio | travas de q |
|---|---|---|---|---|
| `e / 16` | 2,57 px/q | 2,05 | 0,553 | 2 |
| `e / 32` | 2,94 px/q | **0,91** | **0,166** | 1 |
| `e / 64` | 2,95 px/q | 0,96 | 0,172 | 1 |

E o que se vê na tela, deslocamento por quadro:

| | 1 px | 2 px | 3 px | 4 px |
|---|---|---|---|---|
| antes | 5% | 36% | 54% | 3% |
| depois | — | 7% | **90%** | 2% |

A folga de `q` (-7 .. +8) absorve a diferença, e o número de travas não
aumentou. `e / 64` não melhora mais nada, então ficou em `e / 32`.

### O que **não** se resolve assim

- **A alternância de 2 e 3 px é aritmética.** A 2,6 px/quadro nenhum
  arredondamento é uniforme; o `QG += VE` já faz a melhor distribuição
  possível. Só cai se a velocidade do jogo cair.
- **A velocidade média ainda segue a carga.** Para ter velocidade constante
  seria preciso aumentar `PERIOD` até o pior caso do laço (~4 quadros), o que
  deixa o jogo inteiro mais lento. É decisão de jogo, não de engine.
- **Sprites somem por limite de hardware, não por lentidão.** O modo 2 desenha
  8 sprites por linha. Nas linhas com divisa de faixa as máscaras ocupam
  **4 das 8 vagas**; sobram 4 para o jogo. Medido num quadro da fase 1: sete
  linhas seguidas pedindo 9 sprites (4 máscaras + 5 do jogo) — o nono não é
  desenhado.

### Armadilha de medição

**Ler `R#18` do VDP não mede a câmera.** O engine escreve `R#18` uma vez por
faixa, por interrupção de linha; uma amostra por quadro pega a última faixa
escrita (o HUD, `q = 0` sempre). A primeira medição deu "câmera parada em 86%
dos quadros", o que era falso. O que vale é `QTAB+3` (fase do solo) ou `QG`.

### E se `PERIOD` subisse? (medido — o resultado é contraintuitivo)

A ideia era: se o laço nunca conseguir cumprir 2,668 quadros, baixe o ritmo
até ele cumprir, e a velocidade fica constante. **A medida diz que isso não
compra suavidade, só lentidão.**

Trabalho puro do laço (com o ritmo desligado, `PERIOD = #0100`, 400 voltas):

| | quadros |
|---|---|
| p50 | 1,90 |
| p90 | 2,59 |
| p95 | 2,98 |
| p99 | 3,39 |
| máximo | 3,62 |

E o que cada `PERIOD` entrega, 600 quadros da fase 1 em cada:

| `PERIOD` | velocidade | desvio | deslocamento por quadro | uniformidade |
|---|---|---|---|---|
| `#02AB` (2,67 q) — atual | 2,94 px/q | 0,166 | 2px 8% · **3px 90%** · 4px 2% | **90%** |
| `#0300` (3,00 q) | 2,67 px/q | 0,050 | 2px 33% · 3px 67% | 67% |
| `#0380` (3,50 q) | 2,28 px/q | 0,026 | **2px 71%** · 3px 29% | 71% |
| `#0400` (4,00 q) | 1,99 px/q | 0,052 | 1px 2% · **2px 97%** · 3px 1% | **97%** |

O que importa para o olho **não é o desvio da velocidade, é se ela cai perto
de um número inteiro de pixels.** `#0300` e `#0380` têm a velocidade mais
constante de todas e mesmo assim ficam *piores* na tela, porque 2,67 e 2,28
px/quadro obrigam a alternar 2 e 3 px em quase todo quadro.

Só `#0400` supera o ajuste atual — 97% contra 90% — e cobra **33% da
velocidade do jogo** (120 px/s contra os 180 px/s do original; a fase leva
uma vez e meia mais tempo). Pelos 7 pontos percentuais, não compensa.

O caminho que sobra: **travar `VE` no inteiro mais próximo** quando estiver
perto dele, deixando a folga de `q` absorver a diferença — sem mexer na
velocidade média. Foi feito, e está medido na seção seguinte. (A previsão de
"3 px em 100% dos quadros" era otimista: o que saiu foi 98%.)

---

## A trava no inteiro (medido)

`VE` passa por um arredondamento logo antes de ser gravado. Se a fração está a
menos de `VSNAP/256` de um pixel inteiro, vira esse inteiro; fora dessa banda
`VE` passa intacto, e o laço PI mantém o controle de `q`.

```asm
VSNAP   equ 32                  ; snap VE onto a whole pixel within 32/256
        ...
        call CLAMPV
        ld a,l
        cp VSNAP+1
        jr c,DC_SD              ; fração <= VSNAP: desce para H.00
        cp 256-VSNAP
        jr c,DC_SX              ; no meio: deixa como está
        inc h                   ; fração >= 256-VSNAP: sobe para (H+1).00
DC_SD:  ld l,0
DC_SX:  ld (VE),hl
```

Doze bytes. O engine foi de `C000-CDF0` para **`C000-CDFC`** — sobram **4
bytes** antes de `#CE00`, onde começa `VECT`. Não cabe mais nada aqui.

Funciona porque a velocidade que o jogo pede é 8 px a cada `PERIOD` = 2,668
quadros, ou seja **2,998 px/quadro** — já é praticamente 3. O PI sempre esteve
do lado de um pixel inteiro; só faltava encostar nele. O que a trava custa vai
para `q`, e o PI tira de volta no passo seguinte.

### O resultado, na velocidade do jogo (1700 quadros, 34-62 s)

| | sem trava | `VSNAP=32` |
|---|---|---|
| quadros com 3 px limpos | 96% | **98%** |
| o passo muda de tamanho | 7% | **4%** |
| onda lenta (desvio da velocidade em 10 quadros) | 0,088 px | **0,056 px** |
| velocidade média | 3,01 px/q | 3,00 px/q |

Cinco execuções do mesmo teste: quatro deram exatamente estes números e uma
divergiu (o emulador tomou outro rumo). O teste é reprodutível, não infalível.

### Por que a banda é estreita

A primeira versão usava `VSNAP=120`, quase arredondando tudo. Ela ganha dois
pontos a mais na troca de passo e **paga na onda lenta**, que é justamente o
defeito que este laço existe para evitar:

| | passo muda (normal) | onda (normal) | passo muda (rápido) | onda (rápido) |
|---|---|---|---|---|
| sem trava | 7% | 0,088 | 66% | 0,142 |
| `VSNAP=16` | 5% | 0,072 | 67% | 0,132 |
| **`VSNAP=32`** | **4%** | **0,056** | 65% | 0,153 |
| `VSNAP=48` | 4% | 0,074 | 65% | 0,156 |
| `VSNAP=120` | 2% | 0,103 | 26% | **0,227** |

No trecho rápido o jogo pede **6,64 px/quadro**. Nenhum inteiro mostra 6,64, e
forçar um em cima dele só faz o solo andar em rajadas de 7 e rajadas de 6 — o
acelera-e-desacelera de novo, em escala maior. Com a banda estreita a trava só
dispara onde é quase de graça, e o trecho rápido mede o mesmo que sem trava
nenhuma.

É a mesma lição de `PERIOD`: o que o olho lê não é o desvio da velocidade, e
sim se ela cai perto de um inteiro — e quando não cai, é melhor não mentir.

### Os "6% de quadros parados" não existiam

Eu tinha anotado que em 6% dos quadros o solo ficava parado, com `q` no teto de
+8,0. Era erro meu de janela: a medição de 3600 quadros atravessava a sequência
de morte. Contando as chamadas de scroll por segundo:

```
 67 s  o jogo pediu scroll  44 x   passos executados  44
 68 s  o jogo pediu scroll  31 x   passos executados  31
 69 s  o jogo pediu scroll   0 x   passos executados   0
 70 s  o jogo pediu scroll   0 x   passos executados   0
 71 s  o jogo pediu scroll   0 x   passos executados   0
 72 s  o jogo pediu scroll  26 x   passos executados  26
```

O solo parou porque o jogo parou: é a explosão de "YOUR SHIP IS DESTROYED", e o
original para igual. **O engine executou todos os passos que o jogo pediu, em
todos os segundos medidos** — pedidos e passos batem linha a linha. Em jogo de
verdade, e no trecho rápido depois da morte, `q` não encosta no teto em nenhum
quadro.

---

## O limite de 8 sprites por linha (medido e atacado)

O V9938 desenha no máximo **8 sprites por linha** e conta um sprite em todas as
suas 16 linhas, **transparente ou não**. As 18 máscaras do scroll (9 faixas ×
borda esquerda e direita) comem dois desses oito em qualquer linha da tela.

Medindo a tabela de atributos quadro a quadro, 1800 quadros da fase 1:

```
sprites perdidos no total: 450   (0,25 por quadro)   pico de pedidos: 14
linhas que mais estouram: 108(19) 105(18) 106(18) 107(18) 111(18) 109(15) 110(15)
```

**84% de tudo o que o VDP largou caiu nas linhas 104-111.** Não era azar.

### Primeira causa: a pegada de máscara que sobrava caía no pior lugar

As montanhas ocupam 24 linhas (80-103). Duas faixas de máscara cobrem 24 linhas
com 8 de sobra, e essas 8 custam dois sprites onde quer que caiam. Caíam em
104-111, sobre as árvores, que é onde o jogo põe os próprios sprites.

| | linhas | sprites do jogo por linha |
|---|---|---|
| sobra antiga | 104-111 | 1,08 |
| **sobra nova** | **72-79** | **0,30** |

A faixa 72-79 é a mais vazia da tela. Mandar a sobra para lá exige uma máscara
sólida na **metade de baixo** — um terceiro padrão, `HALFBOT`, em `#1EC0`:

```asm
        db 63,MASKPAT           ;        64- 79
        db 71,HALFBOT           ;        80- 87 mountains (a faixa vai de 72 a 87)
        db 87,MASKPAT           ;        88-103 mountains
        db 103,MASKPAT          ;       104-119 trees
        db 119,HALFPAT          ;       120-127 ground
```

O padrão novo saiu **de graça**: os três padrões viraram 12 corridas de 8 bytes
tiradas bit a bit de `DE = #FA50`, o que é 12 bytes mais barato que os dois
laços que havia. A cobertura sólida é idêntica à de antes, conferida na tela.

**450 → 258 sprites perdidos. Pico de 14 para 12.**

### Segunda causa: as cópias de sprite partido

Um sprite que cruza a emenda entre duas faixas é emitido **duas vezes**, cada
metade com o `-q` da sua faixa, para desfazer o `R#18` que a interrupção de
linha dá àquela faixa. São 1592 cópias em 8296 entradas — **19% dos sprites do
jogo gastam dois slots**.

Mas em 13% das vezes as duas faixas estão no mesmo `q`, e aí as duas metades
querem exatamente o mesmo X: a cópia não desenha nada que a entrada principal
já não desenhe. Agora o engine compara os dois `q` antes de enfileirar a cópia.
O espaço veio de `MASKB`, uma tabela de 9 bytes que já não era lida por
ninguém.

**258 → 154 sprites perdidos  (0,09 por quadro, 10 quadros de 1800 afetados).**

### O resultado

| | perdidos em 1800 quadros | por quadro | pico numa linha | quadros afetados |
|---|---|---|---|---|
| antes | 450 | 0,25 | 14 | 26 |
| só remanejando a máscara | 258 | 0,14 | 12 | 12 |
| **+ dispensando a cópia inútil** | **154** | **0,09** | **12** | **10** |

**Uma redução de 66%, sem nenhuma mudança na tela.** De quebra o scroll melhorou
um pouco (99% de quadros com 3 px limpos, onda de 0,056 para 0,043): menos
slots é menos tabela para subir à VRAM por quadro.

O engine ficou em `C000-CDFD`: **3 bytes** antes de `#CE00`.

### O que sobra, e por que eu não fiz

Dispensar a cópia **sempre**, e não só quando os `q` batem, leva os perdidos de
154 para **16** (pico de 9, 4 quadros de 1800). Medido, funciona. Mas custa
imagem: sem a segunda entrada, a metade do sprite que fica na outra faixa sai
deslocada do resto dele. A distribuição medida desse deslocamento:

```
0px 13%   1px 24%   2px 25%   3px 22%   4px 13%   5px 3%   6px 0,4%
```

Ou seja, o sprite se parte na horizontal em até 6 px, e como `q` muda todo
quadro, a emenda tremeria. A nave do jogador fica sobre o chão, cruzando a
emenda das linhas 120: seria ela a tremer. **Trocar 138 sprites perdidos em
1800 quadros por isso não me parece negócio**, mas é julgamento de imagem, não
de medida.

### Duas armadilhas desta rodada

- **`ISR_VB` mudou de endereço** (`#C736` → `#C72B`) porque o engine encolheu.
  Todos os scripts de medição que fixavam o endereço passaram a travar o
  emulador sem dizer nada. Os scripts agora recebem o endereço por variável de
  ambiente; o valor sai de `msx2/engine.bin.sym`, que o build regenera.
- **Duas execuções do mesmo teste com ROMs diferentes divergem.** Comparar
  capturas de tela quadro a quadro entre duas ROMs não funciona: o jogo toma
  outro rumo. O que vale é medir a mesma grandeza nas duas, não diferenciar as
  imagens.

---

## Sob carga: a medida de 66% era de uma cena vazia

A medição acima usou uma entrada gravada em que o jogador fica quase parado.
Repetindo com tiro contínuo e com a ROM dos 4 tipos de inimigo:

| carga | antes | agora |
|---|---|---|
| parado (a medida original) | 450 perdidos / 1800 quadros | 154 |
| **tiro contínuo** | **220** | **nenhum** |

Com tiro contínuo o arranjo novo **não perde um sprite sequer** em 1800
quadros: o pico de pedidos numa linha fica em 8, que é exatamente o que o VDP
desenha.

### A carga em que o limite ainda machuca, e um resultado que não é limpo

Acrescentando manobra à entrada, o jogador bate em inimigo e a tela enche de
explosão. Aí os números ficam grandes — 21306, 14128 e 124 sprites perdidos
para antes, agora e a variante que nunca parte sprites — **mas esses três
números não se comparam entre si**: cada ROM morreu num instante diferente, e
quem domina a conta é o número de explosões, não o arranjo das máscaras. Eles
dizem que sob explosão o limite estoura muito, e que não partir sprites é o
que resolve; não dizem a razão exata entre um e outro.

**É o caso mais forte a favor de dispensar a partição**, e continua valendo o
que está escrito acima: isso custa até 6 px de quebra num sprite que cruza uma
emenda, a nave do jogador inclusive.

**Decidido em 2026-12-20, com os vídeos na mão: fica como está.** A partição
continua. Em jogo com tiro não se perde sprite nenhum, então a quebra só
compraria alguma coisa durante explosão, e não vale a imagem. Não reabrir sem
motivo novo.
