# Guia de estudo para a arguição do compilador C-

Este guia resume como explicar a implementação e responde a perguntas que podem
aparecer na apresentação. As respostas descrevem o código deste repositório;
quando houver uma limitação, ela é indicada em vez de atribuir ao compilador
um comportamento que ele não implementa.

## 1. Explicação do projeto em um minuto

> O compilador recebe um arquivo `.cm`. O scanner Flex transforma os caracteres
> em tokens; o parser Bison verifica a gramática e constrói a AST. Se não houver
> erro sintático, a análise semântica percorre a AST e usa a tabela de símbolos
> para validar declarações, escopos e tipos. Por fim, o gerador percorre a mesma
> AST e produz quádruplas de código intermediário. O programa imprime a tabela,
> a AST e as quádruplas, além de exportar a AST para Graphviz. A tradução para
> instruções da Tiny Machine não está implementada nesta branch.

O fluxo está coordenado em [`src/main.c`](../src/main.c). As fases e seus
arquivos principais são:

| Fase | Arquivo principal | Resultado |
|---|---|---|
| Análise léxica | [`src/scanner.lx`](../src/scanner.lx) | Tokens e localização de linha |
| Análise sintática | [`src/parser.y`](../src/parser.y) | AST |
| Representação da árvore | [`include/ast.h`](../include/ast.h), [`src/ast.c`](../src/ast.c) | Nós, impressão e exportação `.dot` |
| Análise semântica | [`src/semantic.c`](../src/semantic.c) | Validações usando a tabela de símbolos |
| Tabela de símbolos | [`include/symtab.h`](../include/symtab.h), [`src/symtab.c`](../src/symtab.c) | Símbolos organizados por escopo |
| Código intermediário | [`src/gci.c`](../src/gci.c) | Quádruplas de três endereços |

## 2. Scanner e análise léxica

### O que o scanner faz?

O Flex lê os caracteres e devolve tokens como `IF`, `INT`, `ID`, `NUM`, `PLUS`
e `SEMI` para o parser. Para identificadores e números, também preenche o valor
associado ao token em `yylval`: texto para `ID` e inteiro para `NUM`.

### Como reconhece palavras-chave sem confundi-las com identificadores?

As regras das palavras-chave aparecem antes da regra `{ID}`. Quando o texto
coincide com uma palavra-chave, a regra anterior desempata a correspondência.
O Flex também escolhe a correspondência mais longa: por isso, por exemplo,
`integer` inteiro é um identificador, não o token `INT` seguido de outro token.

### Como os comentários e as linhas são tratados?

`%option yylineno` mantém a linha atual. Ao encontrar `/*`, o scanner muda para
o estado exclusivo `COMMENT`, ignora o conteúdo até `*/` e volta ao estado
normal. O início do comentário é guardado para apontar a linha correta se o
arquivo terminar antes do fechamento. Comentários não são aninhados.

### O que acontece com um caractere inválido?

A regra final do scanner chama `lexical_error`, imprime o diagnóstico léxico
com a linha e encerra imediatamente com `EXIT_FAILURE`. Esse erro ocorre antes
da análise sintática.

### Quais limitações léxicas devo lembrar?

Neste projeto, identificadores seguem `[a-zA-Z]+`: não aceitam dígitos ou `_`.
Números são sequências de dígitos. Comentários são apenas de bloco; não há
comentários `//`.

## 3. Bison e análise sintática

### O que o Bison verifica?

Ele verifica se a sequência de tokens forma construções permitidas pela
gramática de C- implementada. Por exemplo, uma declaração local precisa
terminar com `;`. Durante o reconhecimento, as ações das produções constroem a
AST; o parser não verifica, por si só, se uma variável foi declarada.

### Como a AST é construída?

O `%union` define os tipos de valores semânticos dos tokens e não terminais.
As declarações `%token` e `%type` associam cada símbolo ao membro correto.
Nas ações das regras, chamadas como `new_node`, `ast_add_child` e
`append_sibling` criam nós e ligam filhos ou listas.

### Por que uma variável não declarada não é erro do Bison?

Porque `x` tem a forma sintática de um identificador válido. A gramática pode
construir um nó para esse identificador sem saber se `x` existe no escopo. A
análise semântica consulta a tabela de símbolos e detecta o uso não declarado
depois que a AST foi construída.

### Como é resolvido o *dangling else*?

O parser declara as precedências `IF_WITHOUT_ELSE` e `ELSE`. A regra do `if`
sem `else` recebe `%prec IF_WITHOUT_ELSE`; isso faz o `else` ser associado ao
`if` mais próximo que ainda não tem ramo `else`. O caso está coberto por
[`tests/dangling_else.cm`](../tests/dangling_else.cm).

### O parser recupera erros sintáticos?

Há produções com o token especial `error`, por exemplo em declarações e
comandos, que tentam sincronizar no `;` e chamar `yyerrok`. O parser marca
`syntax_has_error` quando chama `yyerror`. Mesmo que consiga continuar e
retornar, `main` encerra a compilação se houve erro sintático; análise
semântica e GCI não são executadas nesse caso.

### Qual é a diferença entre erro sintático e semântico?

- **Sintático:** a sequência de tokens não segue a gramática, como esquecer o
  `;` de uma declaração.
- **Semântico:** a construção está gramaticalmente correta, mas viola uma
  regra de significado, como usar uma variável não declarada ou passar um
  vetor onde a função espera um inteiro escalar.

Em resumo: o Bison verifica a forma; a análise semântica verifica o significado.

## 4. AST

### O que cada nó guarda?

`ASTNode`, em [`include/ast.h`](../include/ast.h), guarda a categoria do nó,
tipo de dado, nome, valor inteiro, linha de origem, até três filhos e um
ponteiro para o próximo irmão (`sibling`). O limite de três filhos é suficiente
para os nós da gramática, como `if` (condição, ramo verdadeiro e `else`
opcional).

### Por que existe `sibling` além de `children`?

Os filhos representam posições estruturais distintas; `sibling` representa
listas de elementos do mesmo nível, como declarações, parâmetros, argumentos e
comandos. Assim, listas não precisam de um tipo de nó adicional para cada
elemento.

### Como a árvore é impressa e liberada?

`src/ast.c` percorre recursivamente os filhos e irmãos para imprimir a AST e
exportá-la para Graphviz. `free_ast` libera os filhos, os irmãos, o nome e o
próprio nó. As strings de nomes são copiadas para que a AST não dependa do
buffer temporário do scanner.

## 5. Tabela de símbolos e escopos

### O que a tabela armazena?

Cada `Symbol` guarda nome, categoria (variável, vetor, função ou parâmetro),
tipo, linha e, para funções, informações dos parâmetros. Cada `Scope` guarda
seu nome, pai e uma coleção de símbolos.

### A tabela é uma hash table?

Não nesta implementação. Os escopos são mantidos em um vetor dinâmico e cada
escopo guarda seus símbolos em outro vetor dinâmico. A busca compara os nomes
linearmente. É uma estrutura simples e adequada ao escopo deste projeto, mas
não tem o tempo médio de busca de uma tabela hash.

### Como funciona o escopo léxico?

Ao entrar em um escopo, a tabela cria um escopo cujo `parent` aponta para o
escopo anterior. `symbol_table_lookup` procura primeiro no escopo atual e
depois sobe pelos pais. Isso permite que uma declaração local esconda uma
declaração externa, enquanto ainda detecta duplicatas dentro do mesmo escopo.
Ao sair, a tabela move `current` para o pai; os escopos permanecem armazenados
para impressão e são liberados ao destruir a tabela.

### Como funções declaradas depois podem ser chamadas?

A análise semântica primeiro declara os símbolos globais de todo o programa e
só depois percorre os corpos das funções. Assim, uma função pode chamar outra
que aparece mais adiante no arquivo.

## 6. Análise semântica

### Quais regras são verificadas?

Em [`src/semantic.c`](../src/semantic.c), a implementação valida, entre
outras:

- declarações duplicadas no mesmo escopo e usos não declarados;
- uso correto de funções, variáveis e vetores;
- quantidade, tipo e forma escalar/vetor dos argumentos;
- expressões, atribuições e condições com valores inteiros escalares;
- compatibilidade entre tipo da função e valor retornado;
- existência de `main`, com retorno `void`, sem parâmetros e como última
  declaração;
- funções predefinidas `input()` (`int`, sem argumentos) e `output(int)`
  (`void`, um argumento inteiro).

### Como o compilador diferencia vetor e escalar?

O símbolo tem uma categoria própria para vetor e para parâmetro vetor. A
análise de uma expressão informa, entre outros dados, se o resultado é vetor e
se pode ser usado como destino de atribuição. A compatibilidade dos argumentos
compara tanto o tipo (`int`/`void`) quanto a forma (`escalar`/`vetor`).

### O compilador verifica tudo que um compilador completo verificaria?

Não. Esta branch termina na GCI; não executa o programa nem gera instruções da
Tiny Machine. Também não faz análise de fluxo para provar que toda função
`int` retorna em todos os caminhos, nem verifica limites de vetor em tempo de
execução. É importante distinguir as verificações implementadas das que
poderiam ser adicionadas.

## 7. Geração de código intermediário

### O que é uma quádrupla?

É uma instrução com quatro campos: operação, primeiro argumento, segundo
argumento e resultado. Por exemplo, `(+, 1, $t0, $t1)` representa uma soma cujo
resultado fica em um temporário. A estrutura `Quad` e o vetor dinâmico de
quádruplas estão em [`include/gci.h`](../include/gci.h).

### Como expressões e atribuições são traduzidas?

O gerador percorre a AST de baixo para cima: calcula subexpressões, cria
temporários sequenciais (`$t0`, `$t1`, ...) e emite uma quádrupla para cada
operação. A atribuição grava o resultado no escalar ou no elemento do vetor.
Leitura e escrita de vetores usam operações próprias, `[]` e `[]=`.

### Como são representados `if` e `while`?

O gerador cria rótulos (`L0`, `L1`, ...) e desvios:

- `if`: avalia a condição, usa `IFF` para saltar o ramo verdadeiro e, se
  houver `else`, usa `GOTO` para pular o ramo alternativo;
- `while`: marca o início, avalia a condição, salta para a saída se for falsa,
  gera o corpo e volta ao início com `GOTO`.

### Como são representadas chamadas e funções?

Os argumentos são avaliados e emitidos como `PARAM`; depois vem `CALL` com o
nome e a quantidade de argumentos. Chamadas que retornam `int` recebem um
temporário; chamadas `void` usam `-` como resultado. Funções são delimitadas
por `FUN` e `END`; o `main` recebe `HALT` ao final.

### Há otimizações?

Não. A GCI é uma tradução direta da AST para quádruplas, sem otimizações.

## 8. `main`, erros, build e testes

### Qual é a responsabilidade de `main.c`?

Ele abre o arquivo, chama `yyparse`, interrompe as fases seguintes se houver
erro sintático, inicializa a tabela de símbolos, chama a análise semântica e,
se ela passar, imprime tabela, AST e GCI. Também exporta `ast.dot` e libera os
recursos.

### Onde aparecem os diagnósticos?

O scanner e o parser escrevem diagnósticos em `stderr`; erros de compilação
retornam código diferente de zero. Erro léxico interrompe imediatamente.
Erros sintáticos podem tentar recuperação, mas impedem as fases seguintes.
Erros semânticos são encontrados na análise da AST e também impedem a geração
de resultados finais.

### O que o script de testes comprova?

[`tests/run_tests.ps1`](../tests/run_tests.ps1) compila o projeto e executa
cada arquivo `.cm`. Arquivos cujo nome começa com `erro_` devem terminar com
código diferente de zero; os demais devem terminar com sucesso. O script salva
saídas em `outputs/<teste>/`. Isso é um teste de compilação e de código de
saída; não executa a semântica dos programas C- nem compara automaticamente
cada quádrupla com uma saída esperada.

### Como o Makefile trata Flex no MinGW?

O [`Makefile`](../Makefile) chama Bison e Flex para gerar os arquivos em
`build/` e compila em C11. As flags `-include io.h` e `-Disatty=_isatty`
fornecem ao scanner gerado a declaração compatível com MinGW para `isatty`.

## 9. Exemplo para explicar o fluxo completo

Considere:

```c
void main(void)
{
    int value;
    value = 1 + 2 * 3;
    output(value);
}
```

Uma explicação possível:

1. O scanner produz tokens como `VOID`, `ID`, `LPAREN`, `INT`, `ID`, `SEMI`,
   `NUM`, `PLUS` e `TIMES`.
2. O Bison reconhece uma função `main`, uma declaração local, uma atribuição e
   uma chamada; as ações constroem os nós correspondentes.
3. A análise semântica declara `value` no escopo de `main`, confirma que o lado
   esquerdo da atribuição é um escalar válido e que `output` recebe um inteiro.
4. A GCI respeita a precedência: calcula `2 * 3` antes de `1 + ...`, armazena
   o valor em `value` e gera a chamada de `output`.

As quádruplas centrais ficam nesta forma:

```text
(*, 2, 3, $t0)
(+, 1, $t0, $t1)
(=, $t1, -, value)
(PARAM, value, -, -)
(CALL, output, 1, -)
```

## 10. Checklist para a apresentação

- Consigo explicar uma produção da gramática e apontar a ação que constrói seu
  nó?
- Consigo explicar por que um erro de nome não declarado é semântico, não
  sintático?
- Consigo desenhar a busca da tabela de símbolos de um escopo interno até o
  global?
- Consigo mostrar como uma expressão vira temporários e como um `while` vira
  rótulos e desvios?
- Consigo dizer quais verificações não estão implementadas, sem afirmar que o
  compilador as faz?
- Consigo rodar `.\tests\run_tests.ps1` e explicar um caso válido e um caso de
  erro?
