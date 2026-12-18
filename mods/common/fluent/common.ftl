## Buttons
button-cancel = Cancelar
button-retry = Tentar novamente
button-back = Voltar
button-continue = Continuar
button-quit = Sair

## Server Orders
notification-custom-rules = Este mapa contém regras personalizadas. A experiência do jogo pode mudar.
notification-two-humans-required = Este servidor requer pelo menos dois jogadores humanos para iniciar uma partida.
notification-unknown-server-command = Comando desconhecido do servidor: { $command }.
notification-admin-start-game = Só o anfitrião pode iniciar a partida.
notification-no-start-until-required-slots-full = Não foi possível iniciar o jogo até que os slots necessários estejam cheios.
notification-no-start-without-players = O jogo não pode começar sem os jogadores.
notification-insufficient-enabled-spawn-points = Ative mais posições iniciais para iniciar a partida.
notification-malformed-command = Comando inválido: { $command }.
notification-state-unchanged-ready = Não é possível alterar o estado quando marcado como pronto.
notification-invalid-faction-selected = Facção inválida selecionada: { $faction }.
notification-state-unchanged-game-started = O estado não pode ser alterado uma vez iniciado o jogo ({ $command }).
notification-requires-host = Só o anfitrião pode fazer isso.
notification-invalid-bot-slot = Não é possível adicionar bots a um slot com outro cliente.
notification-invalid-bot-type = Tipo de bot inválido.
notification-admin-change-map = Apenas a máquina pode mudar o mapa.
notification-player-disconnected = { $player } se desconectou.
notification-team-player-disconnected = { $player } (Equipe { $team }) foi desconectado.
notification-observer-disconnected = { $player } se desconectou.
notification-unknown-map = O mapa não foi encontrado no servidor.
notification-searching-map = Procurando por mapa no Centro de Recursos...
notification-admin-change-configuration = Apenas a máquina pode alterar a configuração.
notification-changed-map = { $player } mudou o mapa para { $map }.
notification-hidden-map-has-been-previewed = Este mapa gerado foi visualizado pelo administrador durante a criação.
notification-you-were-kicked = Você foi expulso do servidor.
notification-admin-kicked = { $admin } expulsou { $player } do servidor.
notification-kicked = { $player } foi expulso do servidor.
notification-temp-ban = { $admin } baniu { $player } temporariamente do servidor.
notification-admin-transfer-admin = Apenas os administradores podem transferir o administrador para outro jogador.
notification-admin-move-spectators = Apenas o anfitrião pode mover os jogadores para espectadores.
notification-empty-slot = Ninguém naquela vaga.
notification-move-spectators = { $admin } moveu { $player } para os espectadores.
notification-nick-changed = { $player } é agora conhecido como { $name }.
notification-player-dropped = Um jogador foi largado após o timing.
notification-connection-problems = { $player } está tendo problemas de conexão.
notification-timeout-dropped = { $player } perdeu a conexão por tempo limite.
notification-timeout-dropped-in =
    { $timeout ->
        [one] { $player } será desconectado em { $timeout } segundo.
       *[other] { $player } será desconectado em { $timeout } segundos.
    }
notification-error-game-started = O jogo já começou.
notification-requires-password = O servidor requer uma senha.
notification-incorrect-password = Senha incorreta.
notification-incompatible-mod = O servidor está executando um mod incompatível.
notification-incompatible-version = O servidor está executando uma versão incompatível.
notification-incompatible-protocol = O servidor está a executar um protocolo incompatível.
notification-you-were-banned = Você foi banido do servidor.
notification-you-were-temp-banned = Você foi temporariamente banido do servidor.
notification-game-full = O jogo está cheio.
notification-new-admin = { $player } é agora o administrador.
notification-invalid-configuration-command = Comando de configuração inválido.
notification-admin-option = Somente a máquina pode definir essa opção.
notification-error-number-teams = Não foi possível analisar o número de equipes: { $raw }.
notification-admin-kick = Só o anfitrião pode expulsar os jogadores.
notification-kick-self = O anfitrião não pode se expulsar.
notification-kick-none = Ninguém naquela vaga.
notification-no-kick-game-started = Apenas espectadores e jogadores derrotados podem ser expulsos após o jogo ter começado.
notification-admin-clear-spawn = Apenas os administradores podem liberar posições iniciais.
notification-spawn-occupied = Você não pode ocupar a mesma posição inicial que outro jogador.
notification-spawn-locked = Esta posição inicial está reservada para outra vaga.
notification-admin-lobby-info = Só a máquina pode definir as informações do lobby.
notification-invalid-lobby-info = Informação de lobby inválida enviada.
notification-player-color-terrain = A cor foi ajustada para ser menos semelhante ao terreno.
notification-player-color-player = A cor foi ajustada para ser menos semelhante a outro jogador.
notification-invalid-player-color = Não foi possível determinar uma cor válida do jogador. Foi selecionada uma cor aleatória.
notification-invalid-error-code = Não foi possível processar a mensagem de erro.
notification-master-server-connected = Comunicação do servidor principal estabelecida.
notification-master-server-error = A comunicação do servidor principal falhou.
notification-game-offline = O jogo não foi anunciado online.
notification-no-port-forward = A porta do servidor não é acessível a partir da internet.
notification-blacklisted-server-name = O nome do servidor contém uma palavra na lista negra.
notification-requires-authentication = O servidor requer que os jogadores tenham uma conta no fórum OpenRA.
notification-no-permission-to-join = Você não tem permissão para se juntar a este servidor.
notification-slot-closed = A sua vaga foi fechada pelo anfitrião.

## ServerOrders, UnitOrders
notification-joined = { $player } se juntou ao jogo.
notification-lobby-disconnected = { $player } saiu da sala.

## UnitOrders
notification-game-has-started = O jogo começou.
notification-game-paused = O jogo foi pausado por { $player }.
notification-game-unpaused = { $player } retomou a partida.

## Server
notification-game-started = O jogo começou.

## PlayerMessageTracker
notification-chat-temp-disabled =
    { $remaining ->
        [one] Chat desativado. Tente novamente em { $remaining } segundo.
       *[other] Chat desativado. Tente novamente em { $remaining } segundos.
    }

## VoteKickTracker
notification-unable-to-start-a-vote = Não foi possível iniciar uma votação.
notification-insufficient-votes-to-kick = Votos insuficientes para expulsar o jogador { $kickee }.
notification-kick-already-voted = Já votou.
notification-vote-kick-started = Jogador { $kicker } começou uma votação para expulsar o jogador { $kickee }.
notification-vote-kick-in-progress = { $percentage }% dos jogadores votaram para expulsar o jogador { $kickee }.
notification-vote-kick-ended = A votação para expulsar { $kickee } falhou.

## ActorEditLogic
label-duplicate-actor-id = Identificador do ator duplicado
label-actor-id = Digite um ID do ator
label-actor-owner = Proprietário

## ActorSelectorLogic
label-actor-type = Tipo: { $actorType }

## CommonSelectorLogic
options-common-selector =
    .search-results = Resultados da Pesquisa
    .all = Tudo
    .multiple = Múltiplo
    .none = Nenhum

## SaveMapLogic
label-unpacked-map = desembalado

dialog-save-map-failed =
    .title = Falha ao salvar o mapa
    .prompt = Veja debug.log para detalhes.
    .confirm = OK

dialog-overwrite-map-failed =
    .title = Atenção
    .prompt = Ao salvar você irá sobrescrever
    um mapa já existente.
    .confirm = Salvar

dialog-overwrite-map-outside-edit =
    .title = Atenção
    .prompt = O mapa foi editado de fora do editor.
    Ao salvar você pode substituir o progresso.
    .confirm = Salvar

notification-save-current-map = O mapa atual foi salvo.

## GameInfoLogic
menu-game-info =
    .objectives = Objetivos
    .briefing = Resumo
    .options = Opções
    .debug = Fraudes
    .chat = Conversar

## GameInfoObjectivesLogic, GameInfoStatsLogic
label-mission-in-progress = Em curso
label-mission-accomplished = Realizado
label-mission-failed = Falhou

## GameInfoStatsLogic
label-mute-player = Mudar este jogador
label-unmute-player = Desativar este jogador
button-kick-player = Expulsar este jogador
button-vote-kick-player = Vote para expulsar este jogador

dialog-kick =
    .title = Expulsar { $player }?
    .prompt = Este jogador não será capaz de voltar ao jogo.
    .confirm = Expulsar

dialog-vote-kick =
    .title = Vote para expulsar { $player }?
    .prompt = Este jogador não será capaz de voltar ao jogo.
    .prompt-break-bots =
    { $bots ->
        [one] Expulsar o administrador do jogo também vai expulsar 1 bot.
       *[other] Expulsar o administrador do jogo também irá expulsar { $bots } Bots.
    }
    .vote-start = Iniciar a Votação
    .vote-for = Votação
    .vote-against = Votar contra
    .vote-cancel = Abstêm-se

notification-vote-kick-disabled = Este servidor não permite expulsão por votação.

## GameTimerLogic
label-paused = Pausa
label-max-speed = Velocidade Máxima
label-replay-speed = Velocidade: { $percentage }%
label-replay-complete = { $percentage }% completo

## LobbyLogic, InGameChatLogic
label-chat-disabled = Bate- papo Desativado
label-chat-availability =
    { $seconds ->
        [one] Chat disponível em { $seconds } segundo...
       *[other] Chat disponível em { $seconds } segundos...
    }

## LobbyLogic, ServerListLogic
label-bot-player = Leitor de IA

## LobbyLogic
notification-lobby-option = { $name }: { $value }.
notification-lobby-option-changed = { $name } alterado para { $value }.
notification-map-bots-disabled = Os bots foram desativados neste mapa.

## IngameMenuLogic
menu-ingame =
    .leave = Sair
    .abort = Interromper a Missão
    .restart = Reiniciar
    .surrender = Rendição
    .load-game = Carregar jogo
    .save-game = Salvar jogo
    .music = Música
    .settings = Configurações
    .return-to-map = Voltar ao mapa
    .resume = Continuar
    .save-map = Salvar mapa
    .exit-map = Sair do Editor de Mapas

dialog-leave-mission =
    .title = Deixar a Missão
    .prompt = Deixar este jogo e voltar ao menu?
    .confirm = Sair
    .cancel = Fica

dialog-restart-mission =
    .title = Reiniciar
    .prompt = Tem certeza de que deseja reiniciar?
    .confirm = Reiniciar
    .cancel = Fica

dialog-surrender =
    .title = Rendição
    .prompt = Tens a certeza que queres render-te?
    .confirm = Rendição
    .cancel = Fica

dialog-error-max-player =
    .title = Erro: O número máximo de jogadores foi excedido
    .prompt = Há muitos jogadores definidos ({ $players }/{ $max }).
    .confirm = Voltar

dialog-exit-map-editor =
    .title = Sair do Editor de Mapas
    .prompt-unsaved = Sair e perder todas as mudanças não salvas?
    .prompt-deleted = O mapa pode ter sido apagado fora do editor
    .confirm-anyway = Sair de qualquer maneira
    .confirm = Sair

dialog-play-map-warning =
    .title = Atenção
    .prompt = O mapa pode ter sido apagado ou contém
    erros que o impedem de ser carregado.
    .cancel = Está bem

dialog-exit-to-map-editor =
    .title = Deixar a Missão
    .prompt = Deixar este jogo e voltar para o editor?
    .confirm = Voltar ao Editor
    .cancel = Fica

## IngamePowerBarLogic
## IngamePowerCounterLogic
label-power-usage = Utilização de Energia: { $usage }/{ $capacity }
label-infinite-power = Infinito

## IngameSiloBarLogic
## IngameCashCounterLogic
label-silo-usage = Utilização do Silo: { $usage }/{ $capacity }

## ObserverShroudSelectorLogic
options-shroud-selector =
    .all-players = Todos os Jogadores
    .disable-shroud = Desativar o Sudário
    .other = Outros

## ObserverStatsLogic
options-observer-stats =
    .none = Informação: Nenhuma
    .basic = Básico
    .economy = Economia
    .production = Produção
    .support-powers = Poderes de apoio
    .combat = Combate
    .army = Exército
    .earnings-graph = Lucros (gráfico)
    .army-graph = Exército (gráfico)

## WorldTooltipLogic
label-unrevealed-terrain = Terreno não revelado

## KickClientLogic
dialog-kick-client =
    .prompt = Expulsar { $player }?

## KickSpectatorsLogic
dialog-kick-spectators =
    .prompt =
    { $count ->
        [one] Quer expulsar um espectador?
       *[other] Quer expulsar { $count } espectadores?
    }

## LobbyLogic
options-slot-admin =
    .add-bots = Adicionar
    .remove-bots = Remover
    .configure-bots = Configurar os Bots
    .teams-count = { $count } Equipes
    .humans-vs-bots = Humanos contra Bots
    .free-for-all = Livre para todos
    .configure-teams = Configurar as Equipes

## LobbyLogic, InGameChatLogic
button-general-chat = Tudo
button-team-chat = Equipe

## LobbyOptionsLogic, MissionBrowserLogic
label-not-available = Não Disponível

## LobbyUtils
options-lobby-slot =
    .slot = Fenda
    .open = Abrir
    .closed = Fechado
    .bots = Bots
    .bots-disabled = Bots Desabilitados

## MapPreviewLogic
label-connecting = Conectando...
label-downloading-map = Baixando { $size } kB
label-downloading-map-progress = Baixando { $size } kB ({ $progress }%)
button-retry-install = Repetir a Instalação
button-retry-search = Repetir a Pesquisa
## also MapChooserLogic
label-created-by = Criado por { $author }

## SpawnSelectorTooltipLogic
label-disabled-spawn = Posição inicial { $spawn } desativada
label-available-spawn = Posição inicial { $spawn } disponível
label-spawn-name = Posição inicial { $spawn }
label-team-spawn = Equipe { $team }  Posição inicial { $spawn }

## DisplaySettingsLogic
options-camera =
    .close = Fechar
    .medium = Médio
    .far = Longe
    .furthest = Mais longe

options-display-mode =
    .windowed = Janela
    .legacy-fullscreen = Ecrã completo (Legado)
    .fullscreen = Ecrã completo

label-video-display-index = Visualização { $number }

options-status-bars =
    .standard = Padrão
    .show-on-damage = Mostrar os Danos
    .always-show = Mostrar Sempre

options-target-lines =
    .automatic = Automático
    .manual = Manual
    .disabled = Desativado

checkbox-frame-limiter = Limitar taxa de quadros ({ $fps } FPS)

## HotkeysSettingsLogic
label-original-notice = O padrão é "{ $key }"
label-duplicate-notice = Já usado para "{ $key }" no contexto { $context }
hotkey-context-any = Qualquer

## GameplaySettingsLogic
auto-save-interval =
    .disabled = Desativado
    .options =
        { $seconds ->
            [one] 1 segundo
           *[other] { $seconds } segundos
        }
    .minute-options =
        { $minutes ->
            [one] 1 minuto
           *[other] { $minutes } minutos
        }

auto-save-max-file-number = { $saves } jogos salvos

## InputSettingsLogic
options-mouse-scroll-type =
    .disabled = Desativado
    .standard = Padrão
    .inverted = Invertida
    .joystick = Joystick

## InputSettingsLogic, IntroductionPromptLogic
options-control-scheme =
    .classic = Classico
    .modern = Moderno
    .otherrts = Outros RTS

## SettingsLogic
dialog-settings-save =
    .title = Reiniciar necessário
    .prompt = Algumas alterações não serão aplicadas até
    o jogo é reiniciado.
    .cancel = Continuar

dialog-settings-restart =
    .title = Reiniciar agora?
    .prompt = Algumas alterações não serão aplicadas até
    o jogo é reiniciado. Recomeçar agora?
    .confirm = Reiniciar agora
    .cancel = Reiniciar mais tarde

dialog-settings-reset =
    .title = Redefinir { $panel }
    .prompt = Tem certeza de que deseja reiniciar
    todas as configurações neste painel?
    .confirm = Redefinir
    .cancel = Cancelar

## AssetBrowserLogic
label-all-packages = Todos os Pacotes
label-length-in-seconds = { $length } s

## ConnectionLogic
label-connecting-to-endpoint = Conectando a { $endpoint }...
label-could-not-connect-to-target = Não foi possível conectar-se a { $target }
label-unknown-error = Erro desconhecido
label-password-required = Senha Necessária
label-connection-failed = Falha na conexão
notification-mod-switch-failed = Não foi possível mudar de mod.

## GameSaveBrowserLogic
dialog-rename-save =
    .title = Renomear jogo salvo
    .prompt = Digite um novo nome de arquivo:
    .confirm = Renomear

dialog-delete-save =
    .title = Excluir o jogo selecionado salvar?
    .prompt = Apagar '{ $save }'.
    .confirm = Apagar

dialog-delete-all-saves =
    .title = Apagar todas as gravações do jogo?
    .prompt =
    { $count ->
        [one] Excluir { $count } jogo salvo.
       *[other] Excluir { $count } jogos salvos.
    }
    .confirm = Apagar Tudo

notification-save-deletion-failed = Não foi possível apagar o jogo salvo '{ $savePath }'. Veja os registros para mais detalhes.

dialog-overwrite-save =
    .title = Sobrescrever o jogo salvo?
    .prompt = Sobrescrever { $file }?
    .confirm = Sobrescrever

## MainMenuLogic
label-loading-news = Carregando notícias
label-news-retrieval-failed = Falha ao obter as notícias: { $message }
label-news-parsing-failed = Não foi possível processar as notícias: { $message }
label-author-datetime = por { $author } às { $datetime }

## MapChooserLogic
label-all-maps = Todos os Mapas
label-no-matches = Sem correspondências
label-player-count =
    { $players ->
        [one] { $players } Jogador
       *[other] { $players } Jogadores
    }
label-map-size-huge = Grande
label-map-size-large = Grande
label-map-size-medium = Médio
label-map-size-small = Pequeno
label-map-searching-count =
    { $count ->
        [one] Pesquisando o Centro de Recursos OpenRA para { $count } mapa...
       *[other] Pesquisando o Centro de Recursos OpenRA para { $count } mapas...
    }
label-map-unavailable-count =
    { $count ->
        [one] { $count } mapa não foi encontrado no OpenRA Resource Center
       *[other] { $count } mapas não foram encontrados no OpenRA Resource Center
    }

notification-map-deletion-failed = Não foi possível apagar o mapa '{ $map }'. Veja o arquivo debug.log para mais detalhes.

dialog-delete-map =
    .title = Apagar mapa
    .prompt = Apagar o mapa '{ $title }'?
    .confirm = Apagar

dialog-delete-all-maps =
    .title = Apagar os mapas
    .prompt = Excluir todos os mapas nesta página?
    .confirm = Apagar

options-order-maps =
    .player-count = Jogadores
    .title = Título
    .date = Data
    .size = Tamanho

button-mapchooser-system-maps-tab = Mapas Oficiais
button-mapchooser-remote-maps-tab = Mapas do Servidor
button-mapchooser-user-maps-tab = Mapas Personalizados
button-mapchooser-generated-maps-tab = Gerar o Mapa

## MissionBrowserLogic
dialog-no-video =
    .title = Vídeo não instalado
    .prompt =
        Os vídeos do jogo podem ser instalados a partir do
        Menu "Gerenciar Conteúdo".
    .cancel = Voltar

dialog-cant-play-video =
    .title = Não foi possível reproduzir o vídeo
    .prompt = Algo correu mal durante a reprodução de vídeo.
    .cancel = Voltar

## MusicPlayerLogic
label-sound-muted = O áudio foi silenciado nas configurações.
label-no-song-playing = Nenhuma canção está tocando

## MuteHotkeyLogic
label-audio-muted = O áudio está mudo.
label-audio-unmuted = Áudio não mutado.

## PlayerProfileLogic
label-loading-player-profile = Carregando o perfil do jogador...
label-loading-player-profile-failed = Falha ao carregar o perfil do jogador.

## ProductionTooltipLogic, EncyclopediaLogic
label-requires = Requer { $prerequisites }.

## ReplayBrowserLogic
label-duration = Duração: { $time }

options-replay-type =
    .singleplayer = Um jogador
    .multiplayer = Multijogador

options-winstate =
    .victory = Vitória
    .defeat = Derrotar

options-save-type =
    .autosave = Salvar automaticamente
    .manual = Gravação manual

options-replay-date =
    .today = Hoje
    .last-week = Últimos 7 dias
    .last-fortnight = Últimos 14 dias
    .last-month = Últimos 30 dias

options-replay-duration =
    .very-short = Menos de 5 min
    .short = Curto (10 min)
    .medium = Médio (30 min)
    .long = Longo (60+ min)

dialog-rename-replay =
    .title = Mudar o Nome da Repetição
    .prompt = Digite um novo nome de arquivo:
    .confirm = Renomear

dialog-delete-replay =
    .title = Apagar a repetição selecionada?
    .prompt = Apagar a repetição { $replay }?
    .confirm = Apagar

dialog-delete-all-replays =
    .title = Apagar todas as repetições selecionadas?
    .prompt =
    { $count ->
        [one] Excluir { $count } replay.
       *[other] Excluir { $count } replays.
    }
    .confirm = Apagar Tudo

notification-replay-deletion-failed = Não foi possível apagar o arquivo de repetição '{ $file }'. Veja o arquivo debug.log para mais detalhes.

## ReplayUtils
-incompatible-replay-recorded = Foi salvo com

dialog-incompatible-replay =
    .title = Repetição Incompatível
    .prompt = Não foi possível reproduzir metadados.
    .confirm = OK
    .prompt-unknown-version = { -incompatible-replay-recorded } uma versão desconhecida.
    .prompt-unknown-mod = { -incompatible-replay-recorded } um mod desconhecido.
    .prompt-unavailable-mod = { -incompatible-replay-recorded } um mod não disponível: { $mod }.
    .prompt-incompatible-version = { -incompatible-replay-recorded } Uma versão incompatível:
    { $version }.
    .prompt-unavailable-map = { -incompatible-replay-recorded } um mapa não disponível:
    { $map }.

# SelectUnitsByTypeHotkeyLogic
nothing-selected = Nada selecionado.

## SelectUnitsByTypeHotkeyLogic, SelectAllUnitsHotkeyLogic
selected-units-across-screen =
    { $units ->
        [one] Uma unidade selecionada na tela.
       *[other] { $units } unidades selecionadas na tela.
    }

selected-units-across-map =
    { $units ->
        [one] Uma unidade selecionada no mapa.
       *[other] { $units } unidades selecionadas no mapa.
    }

## ServerCreationLogic
label-internet-server-nat-A = Servidor de Internet (UPnP/NAT- PMP
label-internet-server-nat-B-enabled = Ativado
label-internet-server-nat-B-not-supported = Não Suportado
label-internet-server-nat-B-disabled = Desativado
label-internet-server-nat-C = ):

label-local-server = Servidor local:

dialog-server-creation-failed =
    .prompt = Não foi possível abrir a porta { $port }.
    .prompt-port-used = Verifique se a porta já está sendo usada.
    .prompt-error = Erro é: "{ $message }" ({ $code }).
    .title = Falha na criação do servidor
    .cancel = Voltar

## ServerListLogic
label-players-online-count =
    { $players ->
        [one] { $players } Jogador Online
       *[other] { $players } Jogadores Online
    }

label-search-status-failed = Não foi possível consultar a lista de servidores.
label-search-status-no-games = Não foram encontrados jogos. Tenta mudar os filtros.
label-no-server-selected = Nenhum Servidor Selecionado

label-map-status-searching = A procurar...
label-map-classification-unknown = Mapa Desconhecido

label-players-count =
    { $players ->
        [0] Sem Jogadores
        [one] Um Jogador
       *[other] { $players } Jogadores
    }

label-bots-count =
    { $bots ->
        [0] Sem Bots
        [one] Um Bot
       *[other] { $bots } Bots
    }

## ServerListLogic, ReplayBrowserLogic, ObserverShroudSelectorLogic
label-players = Jogadores

## ServerListLogic, GameInfoStatsLogic
label-spectators = Espectadores
label-spectators-count =
    { $spectators ->
        [0] Sem Espectadores
        [one] Um Espectador
       *[other] { $spectators } Espectadores
    }

## ServerlistLogic, GameInfoStatsLogic, ObserverShroudSelectorLogic, ReplayBrowserLogic
label-team-name = Equipe { $team }
label-no-team = Sem Equipe

label-playing = Reproduzindo
label-waiting = Esperando

label-other-players-count =
    { $players ->
        [one] Um outro jogador
       *[other] { $players } outros jogadores
    }

label-in-progress-for =
    { $minutes ->
        [0] Em progresso por menos de um minuto.
        [one] Em curso para { $minutes } Um minuto.
       *[other] Em curso para { $minutes } minutos.
    }

label-password-protected = Protegido por senha
label-waiting-for-players = À espera de jogadores
label-server-shutting-down = Servidor desligando
label-unknown-server-state = Estado desconhecido do servidor

## Game
notification-saved-screenshot = Imagem salva { $filename }

## ChatCommands
notification-invalid-command = { $name } não é um comando válido.

## DebugMenuLogic
tooltip-debug-command = Comando de trapaça: { $command }

## DebugVisualizationCommands
description-combat-geometry = comuta a sobreposição da geometria de combate.
description-render-geometry = comuta para renderizar sobreposição de geometria.
description-screen-map-overlay = comuta a sobreposição do mapa do tela.
description-depth-buffer = desativa a sobreposição do buffer de profundidade.
description-actor-tags-overlay = comuta a sobreposição das etiquetas do ator.

## DevCommands
notification-invalid-cash-amount = Montante em dinheiro inválido.
description-toggle-visibility = comuta as verificações de visibilidade e o minimap.
description-give-cash = dá o valor padrão ou especificado de dinheiro.
description-give-cash-all = dá a quantidade padrão ou especificada de dinheiro para todos os jogadores e IA.
description-instant-building = alterna o edifício instantâneo.
description-build-anywhere = comuta a capacidade de construir em qualquer lugar.
description-unlimited-power = comuta o poder infinito.
description-enable-tech = desativa a capacidade de construir tudo.
description-fast-charge = alternâncias quase instantâneas de carga de energia de suporte.
description-dev-cheat-all = Alterna todos os batoteiros e dá-lhe algum dinheiro para o seu problema.
description-dev-crash = Estraga o jogo.
description-levelup-actor = adiciona um número específico de níveis aos atores selecionados.
description-player-experience = adiciona uma quantidade especificada de experiência do jogador ao jogador local.
description-power-outage = causa uma queda de 5 segundos para o jogador local.
description-grow-resources = cresce recursos no mapa.
description-clear-shroud = revela todo o mapa.
description-reset-shroud = esconde o mapa inteiro.
description-heal-selected-actors = cura os actores selecionados.
description-kill-selected-actors = mata actores selecionados.
description-dispose-selected-actors = Disponibiliza os actores selecionados.

## DevCommands, DebugVisualizationCommands, CustomTerrainDebugOverlay, ActorMapOverlay, CellTriggerOverlay, ExitsDebugOverlayManager, HierarchicalPathFinderOverlay, PathFinderOverlay, TerrainGeometryOverlay
notification-cheats-disabled = As fraudes estão desativadas.

## HelpCommands
notification-available-commands = Aqui estão os comandos disponíveis:
description-no-description = Nenhuma descrição disponível.
description-help-description = fornece informações úteis sobre vários comandos.

## PlayerCommands
description-pause-description = pause ou despause o jogo.
description-surrender-description = autodestruir tudo e perder o jogo.

## DeveloperMode, GainsExperience, PowerManager
notification-cheat-used = Trapaça usada: { $cheat } por { $player }{ $suffix }.

## DeveloperMode, DebugVisualizationCommands, CustomTerrainDebugOverlay, ActorMapOverlay, CellTriggerOverlay, ExitsDebugOverlayManager, HierarchicalPathFinderOverlay, PathFinderOverlay, TerrainGeometryOverlay
notification-cheat-enabled = Trapaça ativada: { $cheat } por { $player }.
notification-cheat-disabled = Trapaça desativada: { $cheat } por { $player }.

## CustomTerrainDebugOverlay
description-custom-terrain-debug-overlay = comuta a sobreposição de depuração personalizada do terreno.

## CellTriggerOverlay
description-cell-triggers-overlay = comuta o script ativa a sobreposição.

## HierarchicalPathFinderOverlay
description-hpf-debug-overlay = desativa a sobreposição hierárquica do localizador de caminhos.

## PathFinderOverlay
description-path-debug-overlay = comuta uma visualização da busca de caminhos.

## TerrainGeometryOverlay
description-terrain-geometry-overlay = desativa a sobreposição da geometria do terreno.

## ActorMapOverlay
description-actor-map-overlay = comuta a sobreposição do mapa do ator.

## MapOptions, MissionBrowserLogic
options-game-speed =
    .slowest = Mais lento
    .slower = Mais lento
    .normal = Normal
    .fast = Rápido
    .faster = Mais rápido
    .fastest = Mais rápido

## TimeLimitManager
options-time-limit =
    .no-limit = Sem limite
    .options =
        { $minutes ->
            [one] { $minutes } minuto
           *[other] { $minutes } minutos
        }

notification-time-limit-expired = O prazo expirou.

## EditorActorBrush
notification-added-actor = Adicionado { $name } ({ $id })

## EditorCopyPasteBrush
notification-copied-tiles = Copiado { $tiles } blocos
notification-copied-actors = Copiado { $actors } atores
notification-copied-tiles-actors = Copiado { $tiles } peças e { $actors } atores

## EditorDefaultBrush
notification-selected-area = Área selecionada { $x },{ $y } ({ $width },{ $height })
notification-removed-area = Área removida { $x },{ $y } ({ $width },{ $height })
notification-selected-actor = Ator selecionado { $id }
notification-cleared-selection = Seleção compensada
notification-removed-actor = Removido { $name } ({ $id })
notification-removed-resource = Removido { $type }
notification-moved-actor = Movido { $id } de { $x1 },{ $y1 } para { $x2 },{ $y2 }

## EditorResourceBrush
notification-added-resource =
    { $count ->
       [one] Adicionado uma célula de { $type }
      *[other] Adicionado { $count } Células de { $type }
    }

## EditorTileBrush
notification-added-tile = Adicionado ladrilho { $id }
notification-filled-tile = Cheio de azulejos { $id }

## EditorMarkerLayerBrush
notification-added-marker-tiles-markers =
    .red = vermelho
    .orange = laranja
    .yellow = amarelo
    .green = Verde
    .cyan = ciano
    .blue = azul
    .purple = roxo
    .magenta = magenta
notification-added-marker-tiles =
    { $count ->
       [one] Adicionado { $type } ladrilho marcador
      *[other] Adicionado { $count } { $type } ladrilhos de marcadores
    }
notification-removed-marker-tiles =
    { $count ->
       [one] Tile de marcadores removido
      *[other] Removido { $count } ladrilhos de marcadores
    }
notification-cleared-selected-marker-tiles =
    { $count ->
       [one] Compensado { $type } ladrilho marcador
      *[other] Compensado { $count } { $type } ladrilhos de marcadores
    }
notification-cleared-all-marker-tiles = Compensado { $count } ladrilhos de marcadores

## EditorActionManager
notification-opened = Aberto

## MapOverlaysLogic
mirror-mode =
    .none = Nenhum
    .flip = Inverter
    .rotate = Rodar

## ActorEditLogic
notification-edited-actor = Editada { $name } ({ $id })
notification-edited-actor-id = Editada { $name } ({ $old-id }-> { $new-id })

## ConquestVictoryConditions, StrategicVictoryConditions
notification-player-is-victorious = { $player } venceu.
notification-player-is-defeated = { $player } foi derrotado.

## OrderManager
notification-desync-compare-logs = Fora de sincronia no quadro { $frame }.
    Compare o syncreport.log com outros jogadores.

## WidgetUtils
label-win-state-won = Vencedo
label-win-state-lost = Perdido
label-client-state-disconnected = Foi-se

## Player
enumerated-bot-name =
    { $name } { $number ->
       *[zero] {""}
        [other] { $number }
    }

## ModifiersExts
keycode-modifier =
    .alt = Alt
    .ctrl = Ctrl
    .meta = Meta
    .cmd = Cmd
    .shift = Deslocar
    .none = Nenhum

## KeycodeExts
keycode =
    .unknown = Indefinida
    .return = Retorno
    .escape = Escapar
    .backspace = Backspace
    .tab = Página
    .space = Espaço
    .exclaim = !
    .quotedbl = "
    .hash = #
    .percent = %
    .dollar = $
    .ampersand = &
    .quote = '
    .leftparen = (
    .rightparen = )
    .asterisk = *
    .plus = +
    .comma = ,
    .minus = -
    .period = .
    .slash = /
    .number_0 = 0
    .number_1 = 1
    .number_2 = 2
    .number_3 = 3
    .number_4 = 4
    .number_5 = 5
    .number_6 = 6
    .number_7 = 7
    .number_8 = 8
    .number_9 = 9
    .colon = :
    .semicolon = ;
    .less = <
    .equals = =
    .greater = >
    .question = ?
    .at = @
    .leftbracket = [
    .backslash = \
    .rightbracket = ]
    .caret = ^
    .underscore = _
    .backquote = `
    .a = A
    .b = B
    .c = C
    .d = D
    .e = E
    .f = F
    .g = G
    .h = H
    .i = I
    .j = J
    .k = K
    .l = L
    .m = M
    .n = N
    .o = O
    .p = P
    .q = Q
    .r = R
    .s = S
    .t = T
    .u = U
    .v = V
    .w = W
    .x = X
    .y = Y
    .z = Z
    .capslock = CapsLock
    .f1 = F1
    .f2 = F2
    .f3 = F3
    .f4 = F4
    .f5 = F5
    .f6 = F6
    .f7 = F7
    .f8 = F8
    .f9 = F9
    .f10 = F10
    .f11 = F11
    .f12 = F12
    .printscreen = PrintScreen
    .scrolllock = Deslocar-se
    .pause = Pausa
    .insert = Inserir
    .home = Principal
    .pageup = PageUp
    .delete = Apagar
    .end = Fim
    .pagedown = PageDown
    .right = Certo
    .left = Esquerda
    .down = Descer
    .up = Subir
    .numlockclear = Numlock
    .kp_divide = Teclado /
    .kp_multiply = Teclado *
    .kp_minus = Teclado -
    .kp_plus = Teclado +
    .kp_enter = Teclado Enter
    .kp_1 = Teclado 1
    .kp_2 = Teclado 2
    .kp_3 = Teclado 3
    .kp_4 = Teclado 4
    .kp_5 = Teclado 5
    .kp_6 = Teclado 6
    .kp_7 = Teclado 7
    .kp_8 = Teclado 8
    .kp_9 = Teclado 9
    .kp_0 = Teclado 0
    .kp_period = Teclado.
    .application = Aplicação
    .power = Energia
    .kp_equals = Teclado =
    .f13 = F13
    .f14 = F14
    .f15 = F15
    .f16 = F16
    .f17 = F17
    .f18 = F18
    .f19 = F19
    .f20 = F20
    .f21 = F21
    .f22 = F22
    .f23 = F23
    .f24 = F24
    .execute = Executar
    .help = Ajuda
    .menu = Menu
    .select = Selecionar
    .stop = Parar
    .again = Outra vez
    .undo = Desfazer
    .cut = Cortar
    .copy = Copiar
    .paste = Colar
    .find = Procurar
    .mute = Mudo
    .volumeup = VolumeUp
    .volumedown = VolumeDown
    .kp_comma = Teclado,
    .kp_equalsas400 = Teclado (AS400)
    .alterase = AltErase
    .sysreq = SysReq
    .cancel = Cancelar
    .clear = Limpar
    .prior = Anterior
    .return2 = Retorno
    .separator = Separador
    .out = Sair
    .oper = Oper
    .clearagain = Limpar / Novamente
    .crsel = CrSel
    .exsel = ExSel
    .kp_00 = Teclado 00
    .kp_000 = Teclado 000
    .thousandsseparator = Separador de Milhares
    .decimalseparator = Separador Decimal
    .currencyunit = MoedaUnit
    .currencysubunit = MoedaSubUnit
    .kp_leftparen = Teclado (
    .kp_rightparen = Teclado )
    .kp_leftbrace = Teclado numérico {"{"}
    .kp_rightbrace = Teclado numérico {"}"}
    .kp_tab = Página do Teclado
    .kp_backspace = Espaço de Volta do Teclado
    .kp_a = Teclado A
    .kp_b = Teclado B
    .kp_c = Teclado C
    .kp_d = Teclado D
    .kp_e = Teclado E
    .kp_f = Teclado F
    .kp_xor = Teclado XOR
    .kp_power = Teclado^
    .kp_percent = Teclado %
    .kp_less = Teclado <
    .kp_greater = Teclado >
    .kp_ampersand = Teclado &
    .kp_dblampersand = Teclado &&
    .kp_verticalbar = Teclado
    .kp_dblverticalbar = Teclado
    .kp_colon = Teclado :
    .kp_hash = Teclado #
    .kp_space = Espaço de teclado
    .kp_at = Teclado @
    .kp_exclam = Teclado!
    .kp_memstore = MemStore
    .kp_memrecall = Keypad MemRecall
    .kp_memclear = MemClear do Teclado
    .kp_memadd = MemAdicionar Teclado
    .kp_memsubtract = Subtrair o Teclado Mem
    .kp_memmultiply = MemMultiply
    .kp_memdivide = Teclado MemDivide
    .kp_plusminus = Teclado +/-
    .kp_clear = Teclado Limpar
    .kp_clearentry = Teclado LimparEntry
    .kp_binary = Binário do Teclado
    .kp_octal = Octal do Teclado
    .kp_decimal = Teclado Decimal
    .kp_hexadecimal = Teclado Hexadecimal
    .lctrl = Ctrl Esquerda
    .lshift = Deslocamento da Esquerda
    .lalt = Alt Esquerda
    .lgui = GUI esquerda
    .rctrl = Ctrl Direita
    .rshift = Deslocamento da Direita
    .ralt = Alt à Direita
    .rgui = Interface gráfica direita
    .mode = ModoSwitch
    .audionext = ÁudioSeguinte
    .audioprev = AudioPrev
    .audiostop = AudioStop
    .audioplay = Reprodução de Áudio
    .audiomute = AudioMute
    .mediaselect = MediaSelect
    .www = WWW
    .mail = Correio
    .calculator = Calculadora
    .computer = Computador
    .ac_search = Pesquisa AC
    .ac_home = AC Principal
    .ac_back = AC Voltar
    .ac_forward = AC Avançar
    .ac_stop = Parada AC
    .ac_refresh = Atualizar AC
    .ac_bookmarks = Favoritos AC
    .brightnessdown = BrilhoAbaixo
    .brightnessup = BrilhoCima
    .displayswitch = DisplaySwitch
    .kbdillumtoggle = KBDIllumToggle
    .kbdillumdown = KBDIllumDown
    .kbdillumup = KBDIlumUp
    .eject = Ejetar
    .sleep = Dormir
    .mouse4 = Mouse 4
    .mouse5 = Mouse 5

## MapGeneratorToolLogic
notification-map-generator-generated = Gerado usando { $name }

dialog-notification-map-generator-failed =
    .title = A geração do mapa falhou
    .prompt = Veja debug.log para detalhes.
    .cancel = Demitir

## EditorTilingPathBrush
notification-tiling-path-started = Iniciada a localização do tiling
notification-tiling-path-updated = Caminho atualizado para o tiling
notification-tiling-path-reset = Caminho de revestimento descartado
notification-tiling-path-painted = Caminho de revestimento pintado
