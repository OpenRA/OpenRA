## player.yaml
options-tech-level =
    .low = Baixo
    .medium = Médio
    .no-powers = Sem Superpoderes
    .unrestricted = Sem restrições

checkbox-automatic-concrete =
    .label = Concreto Automático
    .description = Fundações de concreto são automaticamente colocadas em edifícios

notification-insufficient-funds = Fundos insuficientes.
notification-new-construction-options = Novas opções de construção.
notification-cannot-deploy-here = Não é possível implantar aqui.
notification-low-power = Baixa potência.
notification-base-under-attack = Base sob ataque.
notification-ally-under-attack = O nosso aliado está sob ataque.
notification-harvester-under-attack = Coletor sob ataque.
notification-silos-needed = Os Silos precisavam.
notification-no-room-for-new-unit = Não há espaço para nova unidade.
notification-cannot-build-here = Não é possível construir aqui.
notification-one-of-our-buildings-has-been-captured = Um dos nossos edifícios foi capturado.

## world.yaml
notification-game-saved = Jogo salvo.

dropdown-map-worms =
    .label = Vermes
    .description = Vermes vagam pelo mapa, devorando forças despreparadas

options-starting-units =
    .mcv-only = Apenas MCV
    .light-support = Suporte à luz
    .heavy-support = Suporte pesado
    .carryall = MCV + transportador aéreo

resource-spice = Especiaria

faction-random =
    .name = Qualquer
    .description = Casa aleatória
    Uma casa aleatória é escolhida no início do jogo

faction-atreides =
    .name = Atreides
    .description = Casa Atreides
    O nobre Atreides, do mundo da água de Caladan,
    contar com os seus Ornithopters para garantir a superioridade do ar.
    Eles se aliaram aos Fremen, os temíveis
    guerreiros nativos de Dune que podem mover-se sem serem detectados em batalha.

    Variações de Facção:
        - Tanques de combate são equilibrados em termos de velocidade e durabilidade

    Unidades especiais:
        - Granada
        - Fremen
        - Tanque Sonic

    Super-arma:
        - Ataque aéreo

faction-harkonnen =
    .name = Harkonnen
    .description = Casa Harkonnen
    O mal Harkonnen não vai parar em nada para ganhar o controle da especiaria.
    Eles dependem de força bruta e armas atômicas para alcançar seus objetivos:
    A riqueza e a destruição da Casa Atreides.

    Variações de Facção:
        - Tanques de combate são mais duráveis, mas movem-se a uma velocidade mais lenta

    Unidades especiais:
        - Sardaukar
        - Devastador

    Super-arma:
        - Míssil da Mão Mortal

faction-ordos =
    .name = Ordos
    .description = Casa Ordos
    Do mundo gelado de Sigma Draconis IV, os Ordos insidiosos são conhecidos por
    a sua riqueza, ganância e traição. Muitas vezes recorrem a mercenários, sabotagem,
    e proibiu que as tecnologias Ixianas ganhassem vantagem.

    Variações de Facção:
        - triciclos são substituídos por Raider triciclos
        - Tanques de combate são mais rápidos, mas menos duráveis

    Unidades especiais:
        - Raider triciclo
        - Tricotação furtiva de Raider
        - Sabotador
        - Desviador

faction-corrino =
    .name = Corrino

faction-mercenaries =
    .name = Mercenários

faction-smugglers =
    .name = Contrabandistas

faction-fremen =
    .name = Fremen

map-generator-d2k = Gerador de mapas
map-generator-clear = Limpar o Terreno

## defaults.yaml
notification-unit-lost = Unidade perdida.
notification-unit-promoted = Unidade promovida.
notification-enemy-building-captured = Edifício inimigo capturado.
notification-primary-building-selected = Edifício primário selecionado.

## aircraft.yaml
actor-carryall-reinforce =
    .name = Transportador aéreo
    .description =
    Grande nave alada, com destino ao planeta
    Levanta automaticamente coletores de e para os campos de especiaria.
    Leva veículos para plataforma de repaross quando ordenado.

actor-carryall-encyclopedia =
    Transporte automático de coletores entre os Campos Especiarias e Refinarias. Eles também podem pegar unidades e entregá-los para o plataforma de reparos quando ordenado.

    O transportador aéreo é um avião de transporte levemente blindado. É vulnerável aos mísseis e só pode ser atingido por armas antiaéreas.

actor-frigate-name = Fragata

actor-ornithopter =
    .name = Ornitóptero
    .encyclopedia =
    O avião mais rápido em Dune, é levemente blindado e capaz de lançar bombas de 500 lb. Altamente eficaz contra a infantaria e alvos levemente blindados, com a capacidade de danificar outros tipos de armadura.

actor-ornithopter-husk-name = Ornitóptero
actor-carryall-husk-name = Transportador aéreo
actor-carryall-huskvtol-name = Transportador aéreo

## arrakis.yaml
notification-worm-attack = Ataque de minhoca.
notification-worm-sign = Sinal de minhoca.

actor-spicebloom-spawnpoint-name = Ponto de erupção de especiaria
actor-spicebloom-name = Especiaria Bloom
actor-sandworm-name = Verme-de-areia
actor-sietch-name = Fremen Sietch

## defaults.yaml
meta-vehicle-generic-name = Unidade
meta-husk-generic-name = Unidade Destruída
meta-aircrafthusk-generic-name = Unidade
meta-infantry-generic-name = Unidade
meta-plane-generic-name = Unidade
meta-building-generic-name = Estrutura

## husks.yaml
actor-mcv-husk-name = Veículo de construção móvel (destruído)
actor-harvester-husk-name = Coletor de especiarias (destruída)
actor-siege-tank-husk-name = Tanque de cerco (destruído)
actor-missile-tank-husk-name = Tanque de mísseis (destruído)
actor-sonic-tank-husk-name = Tanque Sonic (destruído)
actor-devastator-husk-name = Devastador (destruído)
actor-deviator-husk-name = Desviador (destruído)
meta-combat-tank-husk-name = Tanque de combate (destruído)

## infantry.yaml
actor-light-inf =
    .name = Infantaria ligeira
    .description =
    Infantaria de uso geral.
      Forte contra infantaria
      Fraco contra tanques e artilharia
    .encyclopedia =
    Soldados levemente blindados, equipados com espingardas de assalto RP de 9mm. Eles são eficazes contra a infantaria e veículos levemente blindados.

    A infantaria leve é resistente a mísseis e armas de grande calibre, mas são muito vulneráveis a altos explosivos, fogo e armas de pequeno calibre.

    Resumo:

        - Raio de Explosão: Pequeno
        - Visão: Muito pequena
        - Forte contra Infantaria Leve, Trooper, tanque de mísseis, Desviador
        - Tanque de combate fraco vs, tanque de cerco, Grenadier, triciclo, Tanque Sonic

actor-engineer =
    .name = Engenheiro
    .description =
    Infiltra e captura o inimigo
    estruturas.
      Forte contra edifícios
      Fraco contra tudo
      Reparos de penhascos danificados
    .encyclopedia =
    Pode ser usado para capturar edifícios inimigos.

    Os engenheiros são resistentes ao armamento antitanque, mas são muito vulneráveis a explosivos, fogo e armas pequenas.

    O engenheiro pode reativar a casca destruída para um estado pouco funcional. Isto permite enviar casca para a almofada de reparo mais próxima para reparo completo.

actor-trooper =
    .name = Soldado pesado
    .description =
    Infantaria anti-tanque.
      Forte contra tanques
      Fraco contra infantaria e artilharia
    .encyclopedia =
    Armados com ogivas de mísseis com fios e perfurantes, os soldados são muito eficazes contra veículos e edifícios, mas lutam contra a infantaria.

    Os soldados são resistentes ao armamento antitanque, mas muito vulneráveis a armas de alta explosão, fogo e bala.

    Resumo:

        - Raio de Explosão: Médio
        - Visão: Pequeno
        - Tanque de combate forte vs, tanque de mísseis, Quad, triciclo, Desviador, Edifícios, Defesas
        - Tanque fraco contra cerco, Infantaria Leve, Granadeiros, Tanque Sonic

actor-thumper =
    .name = Infantaria do Tambor
    .description =
    Atrai vermes próximos quando implantados.
      Sem armas
    .encyclopedia =
    Lança um dispositivo de martelar alto que atrai vermes de areia para a área.

actor-fremen =
    .name = Fremen
    .description =
    Unidade de infantaria de elite com espingardas e foguetes.
      Forte contra infantaria e veículos
      Fraco contra artilharia
      Capacidade especial: Invisibilidade
    .encyclopedia =
    Os guerreiros nativos do deserto de Dune, armados com 10 milímetros de assalto Rifles e foguetes. Seu poder de fogo é igualmente eficaz contra a infantaria e veículos.

    As unidades Fremen são muito vulneráveis a armas de alta explosão e balas.

    Resumo:

        - Raio de Explosão: Médio
        - Visão: Pequeno
        - Forte contra Quad, triciclo, tanque de mísseis, tanque de combate, Edifícios Devastador, Defesas
        - Tanque fraco contra cerco, Infantaria Leve, Granadeiros, Tanque Sonic

actor-grenadier =
    .name = Granadeiro
    .description =
    Infantaria com granadas.
      Forte contra edifícios e infantaria
      Fraco contra veículos
    .encyclopedia =
    Uma unidade de artilharia de infantaria forte contra edifícios. Eles têm uma chance de explodir quando mortos, por isso não devem ser agrupados.

    Resumo:

        - Raio de Explosão: Grande
        - Visão: Pequeno
        - Forte contra a infantaria leve, triciclo, tanque de mísseis, tanque de combate, edifícios, defesas
        - Tanque fraco contra cerco, tanque de combate, tanque Sonic, Devastator

actor-sardaukar =
    .name = Sardaukar
    .description =
    Elite Corrino assalto infantaria.
      Forte contra infantaria e veículos
      Fraco contra artilharia
    .encyclopedia =
    Poderosos soldados pesados equipados com uma metralhadora que é eficaz contra a infantaria e um lançador de foguetes para direcionar veículos. Quando esmagada Unidade Explodir e danificar veículo acima dele.

    Resumo:

        - Raio de Explosão: Grande
        - Visão: Pequeno
        - Forte contra triciclo, Quad, tanque de mísseis, tanque de combate, edifícios, defesas
        - Tanque fraco contra cerco, Tanque Sonic, Grenadier, Esmagamento Tanque

actor-mpsardaukar-description =
    Elite Harkonnen assalto infantaria.
      Forte contra infantaria e veículos
      Fraco contra artilharia

actor-saboteur =
    .name = Sabotador
    .description =
    Infantaria astuta com explosivos.
    Torna-se invisível por um tempo limitado.
      Forte contra edifícios, veículos
      Fraco contra tudo
      Habilidade especial: Destrui edifícios e veículos
    .encyclopedia =
    Uma unidade militar especializada de House Ordos, capaz de demolir edifícios e veículos inimigos ao entrar, mas morrendo na explosão resultante. Pode ativar a auto-destruição e os danos perto das unidades inimigas.

    O Sabotador é resistente a armas antitanque, mas muito vulnerável a explosivos, fogo e armas de bala.

actor-nsfremen-description =
    Unidade de infantaria de elite com espingardas e foguetes.
      Forte contra infantaria e veículos
      Fraco contra artilharia

## misc.yaml
actor-crate-name = Caixa
actor-mpspawn-name = (ponto de partida multijogador)
actor-waypoint-name = (ponto de passagem para o comportamento scripted)
actor-camera-name = (área de entrega ao proprietário)
actor-wormspawner-name = (local de surgimento do verme)

actor-upgrade-conyard =
    .name = Melhoria do pátio de construção
    .description =
    Desbloqueia opções de construção adicionais:
    - Laje de betão grande
    - Torre de Foguete

actor-upgrade-barracks =
    .name = Actualização de Barraques
    .description =
    Desbloqueia a infantaria adicional:
    - Soldado
    - Engenheiro
    - Infantaria do Tambor

    Necessário para desbloquear a infantaria específica da fação:
    - Atreides: Granada
    - Harkonnen: Sardaukar

actor-upgrade-light =
    .name = Actualização da Fábrica de Luz
    .description =
    Desbloqueia unidades luminosas adicionais:
    - Míssil Quad

    É necessário desbloquear uma unidade luminosa específica da fação:
    - Ordos: Tricotação furtiva de Raider

actor-upgrade-heavy =
    .name = Atualização de Fábrica Pesada
    .description =
    Desbloqueia opções de construção adicionais:
    - IX Centro de Investigação

    Desbloqueia unidades pesadas adicionais:
    - Tanque de cerco
    - Tanque de mísseis
    - MCV

actor-upgrade-hightech =
    .name = Atualização da fábrica de alta tecnologia
    .description =
    Desbloqueia a super arma Atreides Air Strike.

actor-deathhand =
    .name = Mão da Morte
    .encyclopedia =
    Armado com munições atómicas, detona acima do alvo, causando grandes danos numa vasta área.

## structures.yaml
notification-construction-complete = Construção completa.
notification-unit-ready = Unidade pronta.
notification-repairing = A reparar.
notification-unit-repaired = Unidade reparada.
notification-select-target = Selecione o alvo.
notification-missile-launch-detected = Lançamento de mísseis detectado.
notification-airstrike-ready = Ataque aéreo pronto.
notification-building-lost = Edifício perdido.
notification-reinforcements-have-arrived = Chegaram reforços.
notification-death-hand-missile-prepping = Mísseis da Mão Mortal a preparar-se.
notification-death-hand-missile-ready = Mísseis da Mão Mortal prontos.
notification-fremen-ready = Fremen pronto.
notification-saboteur-ready = Sabotador pronto.

meta-concrete =
    .generic-name = Estrutura
    .description =
    Fornece uma base forte que
    protege contra danos no terreno.

actor-concrete-a =
    .name = Slab de betão
    .encyclopedia =
    Edifícios não construídos em um Slab de Concreto irão suportar danos contínuos do duro ambiente desértico de Dune. Embora os reparos sejam possíveis, a colocação de estruturas no concreto impede o intemperismo contínuo.

    O concreto é vulnerável à maioria das armas e não pode ser reparado uma vez danificado.

actor-concrete-b-name = Laje de betão grande

actor-construction-yard =
    .name = Pátio de construção
    .description = Produz estruturas.
    .encyclopedia =
    Servindo como base de qualquer base construída em Arrakis, o pátio de construção produz uma pequena quantidade de energia e permite a construção de novas estruturas. Protejam esta estrutura! É fundamental para o sucesso da sua base.

    Os estaleiros de construção são bastante fortes, mas vulneráveis a todas as armas em graus variados.

actor-wind-trap =
    .name = Coletor de vento
    .description =
    Fornecimento de energia a outros
    estruturas.
    .encyclopedia =
    Produz energia e água para a sua base. Grandes dutos acima do solo fundem correntes de vento subterrâneas em turbinas maciças, que impulsionam geradores de energia e extratores de umidade.

    Coletores de vento são vulneráveis à maioria das armas.

actor-barracks =
    .name = Quartel
    .description = Infantaria de comboios.
    .encyclopedia =
    Necessário para produzir e treinar unidades de infantaria leve, ele pode ser atualizado para treinar infantaria avançada em missões posteriores.

    Os quartéis são vulneráveis à maioria das armas.

actor-refinery =
    .name = Refinaria de especiaria
    .description =
    Os coletores descarregam a especiaria aqui
    para processamento.
    .encyclopedia =
    A base de toda a produção de especiaria em Dune. Os coletores transportam a especiaria extraída para a Refinaria, onde é convertido em créditos. A especiaria refinada é automaticamente distribuído para Silos e Refinarias para armazenamento. Cada refinaria pode armazenar especiaria. Um coletor de especiaria é entregue pelo transportador aéreo uma vez que uma refinaria é construída.

    As refinarias são vulneráveis à maioria das armas.

actor-silo =
    .name = Silo
    .description = Armazena o excesso de especiarias colhidas.
    .encyclopedia =
    Armazena a especiaria extraída. Qualquer excedente das refinarias é uniformemente distribuído entre todos os Silos disponíveis. Se a capacidade de armazenamento for excedida, o excesso de Especiaria é perdido. Os Silos destruídos ou capturados redistribuem o seu conteúdo, desde que haja espaço suficiente.

    O Silo Especiaria é vulnerável à maioria das armas.

actor-light-factory =
    .name = Fábrica de Luz
    .description = Produz veículos leves.
    .encyclopedia =
    Necessário produzir veículos de combate pequenos e levemente blindados. Ele pode ser atualizado em missões posteriores para fabricar veículos leves mais avançados.

    Uma Fábrica de Luz é vulnerável à maioria das armas.

actor-heavy-factory =
    .name = Fábrica Pesada
    .description = Produz veículos pesados.
    .encyclopedia =
    Permite a construção de veículos pesados, como coletores e tanques de combate. Com upgrades, ele desbloqueia veículos avançados, embora alguns possam exigir edifícios adicionais.

    A Fábrica Pesada é vulnerável à maioria das armas.

actor-outpost =
    .name = Posto avançado
    .description =
    Fornece um mapa do campo de batalha.
    Requer energia para funcionar.
    Detecta unidades furtivas.
    .encyclopedia =
    Uma vez disponível energia suficiente, o Posto Avançado de Radar ativa-se, fornecendo um mapa de radar.

    O Posto Avançado Radar é vulnerável à maioria das armas.

actor-starport =
    .name = Porto espacial
    .description = Gota para reforços rápidos, a um preço.
    .encyclopedia =
    Desbloqueia o comércio intergaláctico com a Associação de Mercadores da CHOAM, onde veículos e unidades aéreas podem ser comprados a taxas variáveis. Esta instalação é essencial para a aquisição de unidades da Guild.

    Mesmo com armadura pesada, o porto espacial é vulnerável à maioria das armas.

actor-wall =
    .name = Muro de concreto
    .generic-name = Estrutura
    .description = Para unidades e bloqueia fogo inimigo.
    .encyclopedia =
    As barreiras defensivas mais eficazes em Dune, bloqueando o fogo do tanque e impedindo o movimento da unidade.

    As paredes só podem ser danificadas por armas explosivas, mísseis e cartuchos. Semelhante ao concreto Slabs, eles não podem ser reparados uma vez danificados.

actor-medium-gun-turret =
    .name = Torre de Armas
    .description =
    Estrutura defensiva. Detecta unidades furtivas.
      Forte contra blindagem leves
      Média contra Infantaria
      Fraco contra tanques e aeronaves
    .encyclopedia =
    Uma arma de médio alcance que é eficaz contra todos os tipos de veículos, particularmente fortemente blindados. Dispara automaticamente sobre qualquer unidade inimiga dentro do seu alcance e requer poder para operar.

    A Torre de Armas é resistente a armas de pequeno calibre e explosivos, mas vulnerável a mísseis e explosivos pesados.

actor-large-gun-turret =
    .name = Torre de Foguete
    .description =
    Estrutura defensiva. Detecta unidades furtivas.
    Requer energia para funcionar.
      Forte contra tanques, aeronave, alvos em movimento
      Fraco contra infantaria
    .encyclopedia =
    Uma estrutura defensiva reforçada com uma maior faixa e velocidade de fogo mais rápida do que a Torre de Armas. Seu sistema avançado de mira requer energia para operar.

    A Torre de Foguetes é resistente a armas de fogo e armas explosivas, mas vulnerável a mísseis e armas de alto calibre.

actor-repair-pad =
    .name = Plataforma de reparos
    .description =
    Repara veículos.
    Permite que MCVs sejam construídos.
    .encyclopedia =
    Repara unidades por uma fração de seu custo de produção.

    O plataforma de reparos é vulnerável à maioria das armas.

actor-high-tech-factory =
    .name = Fábrica de alta tecnologia
    .description = Desbloqueia tecnologia avançada.
    .airstrikepower-name = Ataque aéreo
    .airstrikepower-description = Os ornitópteros bombardeiam o alvo.
    .encyclopedia =
    Produz unidades aéreas, e é necessário para construir transportador aéreos. A Casa Atreides pode atualizar esta instalação para construir Ornithopters para ataques aéreos em missões posteriores.

    A High Tech Factory é vulnerável à maioria das armas.

actor-research-centre =
    .name = IX Centro de Investigação
    .description = Desbloqueia tanques avançados.
    .encyclopedia =
    Fornece melhorias tecnológicas para ambas as estruturas e veículos. Esta instalação é necessária para desenvolver armas e protótipos especiais avançados.

    O IX Centro de Investigação é vulnerável à maioria das armas.

actor-palace =
    .name = Palácio
    .description = Desbloqueia a infantaria de elite e armas.
    .encyclopedia =
    Serve como o centro de comando uma vez construído, oferecendo opções adicionais e armas especiais.

    Mesmo com armadura pesada, o Palácio é vulnerável à maioria das armas.
    .nukepower-name = Mão da Morte
    .nukepower-description = Lança um míssil atómico no local do alvo.
    .produceactorpower-fremen-name = Recrutar Fremen
    .produceactorpower-fremen-description = Unidade de infantaria de elite com espingardas e foguetes.
      Forte contra infantaria e veículos
      Fraco contra artilharia
      Capacidade especial: Invisibilidade
    .produceactorpower-saboteur-name = Sabotador de Recrutamento
    .produceactorpower-saboteur-description = Infantaria astuta com explosivos.
    Pode ser implantado para se tornar invisível por um tempo limitado.
      Forte contra edifícios
      Fraco contra tudo
      Habilidade especial: Destrui edifícios

## vehicles.yaml
actor-mcv =
    .name = Veículo de construção móvel
    .description =
    Coloca-se num estaleiro de construção.
      Sem armas
    .encyclopedia =
    Deve ser levado para uma área onde possa ser implantado. Depois de encontrar uma superfície de rocha adequada, o MCV pode ser transformado em um estaleiro de construção.

    MCVs são resistentes a balas e explosivos de luz. São vulneráveis a mísseis e armas de alto calibre.

actor-harvester =
    .name = Coletor de especiaria
    .description =
    Coleta Especiaria para processamento.
      Sem armas
    .encyclopedia =
    Resistente a balas, e até certo ponto, explosivos altos. São vulneráveis a mísseis e armas de alto calibre.

    Uma Coletor está incluída com uma Refinaria.

actor-trike =
    .name = Triciclo
    .description =
    Vestígio rápido.
      Forte contra infantaria
      Fraco contra tanques
    .encyclopedia =
    Veículos levemente blindados, de três rodas armados com metralhadoras pesadas, eficazes contra infantaria e veículos levemente blindados.

    triciclos são vulneráveis à maioria das armas, armas de alto calibre são ligeiramente menos eficazes contra eles.

    Resumo:

        - Raio de Explosão: Pequeno
        - Visão: Grande
        - Forte contra Infantaria Leve, Trooper, tanque de mísseis, Desviador
        - Tanque fraco contra combate, tanque de cerco, Grenadier, Sardaukars

    Dica: triciclo tem 0,5 vantagem de alcance contra infantaria leve. Levem-nos para trás assim que a infantaria se aproximar.

actor-quad =
    .name = Quadriciclo lança-mísseis
    .description =
    Escoteiro de Mísseis.
      Forte contra veículos
      Fraco contra infantaria, tanques
    .encyclopedia =
    Superior ao triciclo em armadura e poder de fogo, o quadriciclo é um veículo de quatro rodas disparando foguetes perfurantes. É eficaz contra a maioria dos veículos.

    quadriciclos são resistentes a balas e, em menor grau, explosivos. São vulneráveis a mísseis e armas de alto calibre.

    Resumo:

        - Raio de Explosão: Médio
        - Visão: Médio
        - Tanques Fortes contra Cerco, Tanques Sónicos, Edifícios.
        - Tanques de combate fracos vs, soldados, tanques de mísseis

    Dica: quadriciclo tem grande imprecisão contra alvos em movimento. Aproxima-te o mais possível do alvo para obteres o máximo de danos.

actor-siege-tank =
    .name = Tanque de cerco
    .description =
    Artilharia de cerco.
      Forte contra infantaria e edifícios
      Fraco contra tanques
    .encyclopedia =
    Incrivelmente eficaz contra a infantaria e veículos levemente blindados, mas luta contra alvos fortemente blindados. Tem um longo alcance de tiro.

    Tanques de cerco são resistentes a balas, e até certo ponto, explosivos. São vulneráveis a mísseis e armas de alto calibre.

    Grandes cargas de bombas explosivas são motivo de grande explosão após o veículo ser destruído.

    Resumo:

        - Raio de Explosão: Grande
        - Visão: Grande
        - Forte contra qualquer Infantaria, triciclo, Desviador
        - Tanque fraco contra combate, Quad, tanque de mísseis

    Dica: Tanque de cerco pode atirar beyound eles alcance de visão.

actor-missile-tank =
    .name = Tanque de Mísseis
    .description =
    Artilharia de Foguetes.
      Forte contra veículos, edifícios e aeronaves
      Fraco contra infantaria
    .encyclopedia =
    Abate aviões e é eficaz contra a maioria dos alvos, exceto infantaria.

    Os tanques de mísseis são vulneráveis à maioria das armas, armas de alto calibre são ligeiramente menos eficazes.

    Resumo:

        - Raio de Explosão: Médio
        - Visão: Grande
        - Tanque Forte contra Combate, Devastator, Quad
        - Fraco contra qualquer tipo de infantaria, triciclo, Stealth Raider

    Dica: O tanque de mísseis pode disparar além do alcance da visão.


actor-sonic-tank =
    .name = Tanque Sonic
    .description =
    Dispara choques sónicos.
      Forte contra infantaria e veículos
      Fraco contra tanques, artilharia de foguetes
    .encyclopedia =
    Mais eficaz contra a infantaria e veículos levemente blindados, mas mais fraco contra alvos blindados.

    As suas ondas sonoras danificam todas as unidades no seu caminho.

    Resistente a balas e pequenos explosivos, mas vulnerável a mísseis e armas de alto calibre.

    Resumo:

        - Raio de explosão: Muito grande
        - Visão: Médio
        - Forte: qualquer Infantaria, tanque de cerco, tanque de mísseis, Desviador
        - Tanque fraco contra combate, Quad, Devastator

    Dica: A força da onda Sonic aumenta com o intervalo. Tente disparar ao alcance máximo para obter o máximo de danos.

actor-devastator =
    .name = Devastador
    .description =
    Tanque Super Pesado.
      Forte contra tanques
      Fraco contra rocket
    .encyclopedia =
    Como o tanque mais poderoso em Dune, o Devastator é lento, mas altamente eficaz contra a maioria das unidades. Dispara cargas de plasma duplas e pode autodestruir-se ao comando, danificando unidades e estruturas próximas.

    Resistente a balas e explosivos, mas vulnerável a mísseis e armas de alto calibre.

    Resumo:

        - Raio de Explosão: Grande
        - Visão: Médio
        - Forte: Tanque de combate, tanque de cerco, infantaria leve, tanque Sonic
        - Fraco contra Troopers, tanque de mísseis, Desviador

    Dica: Devastator é vulnerável contra muitos soldados. Em vez disso, usa a autodestruição.

actor-raider =
    .name = Triciclo de ataque
    .description =
    Melhorou o Scout.
      Forte contra infantaria e leves
      Fraco contra tanques
    .encyclopedia =
    Os Raider triciclos, atualizados pela House Ordos, têm maior poder de fogo, velocidade e armadura. Equipados com canhões duplos de 20mm, eles são fortes contra infantaria e veículos levemente blindados.

    Os assaltantes são vulneráveis à maioria das armas, embora as armas de alto calibre (tanques de combate) sejam um pouco menos eficazes contra eles.

    Resumo:

        - Raio de explosão: pequeno
        - Visão: Grande
        - Infantaria Forte contra Luz, Trooper, tanque de mísseis, Desviador, triciclo
        - Tanque fraco contra combate, tanque de cerco, Grenadier, Sardaukars, Quad

actor-stealth-raider =
    .name = triciclo de Raider Stealth
    .description =
    triciclo Raider Invisível.
      Forte contra infantaria e leves
      Fraco contra tanques
    .encyclopedia =
    Uma versão camuflada do Raider, boa para ataques furtivos. Descasca quando dispara as suas metralhadoras.

    Resumo:

        - Raio de Explosão: Pequeno
        - Visão: Grande
        - Infantaria Forte contra Luz, Trooper, tanque de mísseis, Desviador, triciclo
        - Tanque fraco contra combate, tanque de cerco, Grenadier, Sardaukars

    Dica: Tanques de cerco e mísseis podem atirar beyound eles visão. Use o Raider Stealth para estender sua visão para que possam atirar ao alcance máximo.

actor-deviator =
    .name = Desviador
    .description =
    Dispara uma ogiva que muda o
    A lealdade dos veículos inimigos.
    .encyclopedia =
    Dispara mísseis que libertam uma nuvem de silício, alterando temporariamente a lealdade de veículos visados. O pessoal é apenas ligeiramente afetado pela nuvem.

    O Desviador é vulnerável à maioria das armas, armas de alto calibre são ligeiramente menos eficazes.

    Resumo:

        - Raio de Explosão: Pequeno
        - Visão: Médio
        - Tanque de combate forte vs, Quad, Devastator, tanque de mísseis
        - Fraco contra qualquer infantaria, tanque de mísseis, tanque Sonic, triciclo

    Dica: O tempo de recarga do desviador é muito longo. Você segura fogo para alguns desviadores em sua mistura para sempre ter mísseis prontos quando a oportunidade subir.


meta-combat-tank-description =
    Tanque de batalha principal.
      Forte contra tanques
      Fraco contra infantaria

actor-combat-tank-a =
    .name = Tanque de combate Atreides
    .encyclopedia =
    Eficaz contra a maioria dos veículos, mas menos adequado contra alvos levemente blindados.

    Resistente a balas e explosivos pesados, mas vulnerável a mísseis e armas de alto calibre. Atreides Combat Tank é um bom compromisso entre mobilidade e Armor com leve vantagem de alcance.

    Resumo:

        - Raio de explosão: meio
        - Visão: Médio
        - Tanque de combate forte vs, tanque de cerco, Quad, Tanque Sonic
        - Fraco contra Trooper, tanque de mísseis, Devastator, Desviador

    Bônus do tanque Atreides: melhor alcance

actor-combat-tank-h =
    .name = Tanque de combate Harkonnen
    .encyclopedia =
    Eficaz contra a maioria dos veículos, mas menos adequado contra alvos levemente blindados.

    Mais forte do que os seus homólogos, mas também mais lento e com menor taxa de fogo.

    Resumo:

        - Raio de explosão: meio
        - Visão: Médio
        - Tanque de combate forte vs, tanque de cerco, Quad, Tanque Sonic
        - Fraco contra Trooper, tanque de mísseis, Devastator, Desviador

    Bônus do tanque Harkonnen: Armadura mais forte

actor-combat-tank-o =
    .name = Tanque de combate Ordos
    .encyclopedia =
    Eficaz contra a maioria dos veículos, mas menos adequado contra alvos levemente blindados.

    A variante mais rápida do Tanque de Combate, mas também a mais fraca. Melhor taxa de fogo do que os seus homólogos.

    Resumo:

        - Raio de explosão: meio
        - Visão: Médio
        - Tanque de combate forte vs, tanque de cerco, Quad, Tanque Sonic
        - Fraco contra Trooper, tanque de mísseis, Devastator, Desviador

    Bónus de tanque Ordos: taxa de incêndio

meta-destroyabletile =
    .generic-name = Passagem (destrutível)
    .name = Passagem (destrutível)

meta-destroyedtile =
    .generic-name = Passagem (reparável)
    .name = Passagem (reparável)

## ai.yaml
bot-omnius =
    .name = Omnius

bot-vidius =
    .name = Vidious

bot-gladius =
    .name = Gladius

## map-generators.yaml
label-random-map = Mapa aleatório
label-clear-map-generator-option-tile = Bloco
label-clear-map-generator-choice-tile-sand =
   .label = Areia
label-clear-map-generator-choice-tile-concrete =
   .label = Concreto
label-clear-map-generator-choice-tile-dune =
   .label = Duna
label-clear-map-generator-choice-tile-rock =
   .label = Rocha
label-clear-map-generator-choice-tile-platform =
   .label = Plataforma

label-d2k-map-generator-option-seed = Sementes
label-d2k-map-generator-option-terrain-type = Tipo de terreno
label-d2k-map-generator-choice-terrain-type-rocky =
   .label = Rochoso
label-d2k-map-generator-choice-terrain-type-rough =
   .label = Difícil
label-d2k-map-generator-choice-terrain-type-flat =
   .label = Plana
label-d2k-map-generator-choice-terrain-type-pockets =
   .label = Bolsos
label-d2k-map-generator-option-players = Jogadores

label-d2k-map-generator-option-symmetry = Simetria
label-d2k-map-generator-choice-mirror-none =
   .label = Nenhum
label-d2k-map-generator-choice-symmetry-mirror-horizontal =
   .label = Espelho Horizontal
label-d2k-map-generator-choice-symmetry-mirror-vertical =
   .label = Espelho Vertical
label-d2k-map-generator-choice-symmetry-mirror-diagonal-tl =
   .label = Diagonal do Espelho (Top-Esquerda)
label-d2k-map-generator-choice-symmetry-mirror-diagonal-tr =
   .label = Diagonal do Espelho (Top- Direita)
label-d2k-map-generator-choice-symmetry-mirror-2-rotations =
   .label = 2 Rotações
label-d2k-map-generator-choice-symmetry-mirror-3-rotations =
   .label = 3 Rotações
label-d2k-map-generator-choice-symmetry-mirror-4-rotations =
   .label = 4 Rotações
label-d2k-map-generator-choice-symmetry-mirror-5-rotations =
   .label = 5 Rotações
label-d2k-map-generator-choice-symmetry-mirror-6-rotations =
   .label = 6 Rotações
label-d2k-map-generator-choice-symmetry-mirror-7-rotations =
   .label = 7 Rotações
label-d2k-map-generator-choice-symmetry-mirror-8-rotations =
   .label = 8 Rotações

label-d2k-map-generator-option-resources = Recursos
label-d2k-map-generator-choice-resources-none =
   .label = Nenhum
label-d2k-map-generator-choice-resources-low =
   .label = Baixo
label-d2k-map-generator-choice-resources-medium =
   .label = Médio
label-d2k-map-generator-choice-resources-high =
   .label = Alto
label-d2k-map-generator-choice-resources-very-high =
   .label = Muito Alto
label-d2k-map-generator-choice-resources-full =
   .label = Completo

label-d2k-map-generator-option-worms = Vermes
label-d2k-map-generator-choice-worms-none =
   .label = Nenhum
label-d2k-map-generator-choice-worms-low =
   .label = Baixo
label-d2k-map-generator-choice-worms-medium =
   .label = Médio
label-d2k-map-generator-choice-worms-high =
   .label = Alto

label-d2k-map-generator-option-density = Densidade
label-d2k-map-generator-choice-density-players =
   .label = Escalar com os jogadores
label-d2k-map-generator-choice-density-area-and-players =
   .label = Escala com tamanho e jogadores
label-d2k-map-generator-choice-density-area-very-low =
   .label = Muito Baixo
label-d2k-map-generator-choice-density-area-low =
   .label = Baixo
label-d2k-map-generator-choice-density-area-medium =
   .label = Médio
label-d2k-map-generator-choice-density-area-high =
   .label = Alto
label-d2k-map-generator-choice-density-area-very-high =
   .label = Muito Alto
