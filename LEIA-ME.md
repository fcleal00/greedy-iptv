# Greedy IPTV

Três categorias: **TV**, **Filmes** e **Séries**. Filmes e Séries têm duas origens: *Sob demanda*
(Internet Archive, domínio público / Creative Commons) e *Canais ao vivo* (canais gratuitos de filmes e séries).
Cada lista tem menus de País, Gênero (TV) ou Década (sob demanda) e **Ordenar por**: nome A–Z, Z–A,
número, país, link funcionando primeiro, favoritos primeiro, vistos recentemente, mais populares, ano.
O app já abre com os canais carregados (cópia embutida de 07/12/2026) e se atualiza sozinho todo dia.

## Fontes (todas open-source, só links públicos dos próprios canais)
| O quê | Repositório | Link raw |
|---|---|---|
| Canais BR | Free-TV/IPTV | https://raw.githubusercontent.com/Free-TV/IPTV/master/playlists/playlist_brazil.m3u8 |
| Canais EUA | Free-TV/IPTV | https://raw.githubusercontent.com/Free-TV/IPTV/master/playlists/playlist_usa.m3u8 |
| Canais BR | iptv-org/iptv | https://iptv-org.github.io/iptv/countries/br.m3u (espelho …/iptv-org/iptv/master/streams/br.m3u) |
| Canais EUA | iptv-org/iptv | https://iptv-org.github.io/iptv/countries/us.m3u (espelho …/iptv-org/iptv/master/streams/us.m3u) |
| Tipo de conteúdo | iptv-org/database | https://raw.githubusercontent.com/iptv-org/database/master/data/channels.csv |
| Grade EUA | iptv-org/epg (GUIDES.md) | https://epg.kanya.io/us/guide.xml.gz |
| Grade Brasil | iptv-org/epg (gerada no seu GitHub) | sites claro.com.br e vivoplay.com.br |
| Filmes sob demanda | Internet Archive · feature_films | https://archive.org/details/feature_films (só licença domínio público/CC) |
| Séries sob demanda | Internet Archive · classic_tv | https://archive.org/details/classic_tv (só licença domínio público/CC) |
| Filmes sob demanda | WikiFlix / Wikidata | query.wikidata.org — filmes com status "domínio público" e vídeo (1.292 hoje) |
| Filmes sob demanda | Library of Congress | National Screening Room — só títulos com MP4 para download (648 no acervo) |
| Canais de filmes/séries do mundo | iptv-org (categorias) | https://iptv-org.github.io/iptv/categories/movies.m3u e …/series.m3u |

Atalhos (abrem no site oficial, sem integração): Tela Brasil (gov.br), Libreflix, Itaú Cultural Play, Spcine Play.
No iPhone, o WikiFlix entra só com filmes que têm cópia no Internet Archive (o iPhone não toca WebM do Commons).

## Guia de TV (XMLTV)
Aba **📅 Guia** (web) / **Guia** (iPhone):
- **Web:** grade canal × horário (12 h visíveis, navega de 2 em 2 h, linha do "agora"), busca de programas,
  filtro (favoritos, TV, filmes, séries, país), detalhes do programa (episódio, categorias, classificação,
  sinopse), **Assistir** e **Lembrar** (aviso com a página aberta e notificação do navegador).
- **iPhone:** "o que passa" em qualquer horário das próximas 24 h, programação completa por canal,
  detalhes, **Assistir** e **Lembrar** (notificação 1 minuto antes).
- Fontes XMLTV (Listas → Guia (XMLTV)): guia aberto dos EUA (iptv-org/epg), guia indicado pela própria lista
  (`x-tvg-url` / `url-tvg`), guia do provedor Xtream (`xmltv.php`, automático), seu `epg.xml.gz` do GitHub
  e quantos outros links .xml/.xml.gz você quiser. Mostra o status de cada fonte (canais e programas).
- Liga programa ao canal pelo `tvg-id` (ignorando @SD/@HD) **ou pelo nome do canal** (para listas sem tvg-id).
- Guarda as próximas 26 h; na web fica em cache no aparelho e abre na hora.

## Desenhos (até 2000) e Clipes
- **Desenhos:** só sob demanda e só conteúdo até 2000. Fontes: Wikidata/WikiFlix (animação com status
  "domínio público" e vídeo — 470 títulos hoje) e o acervo "Classic Cartoons" do Internet Archive (só licença
  domínio público/CC). Títulos depois de 2000 são descartados; ano desconhecido entra (acervos de clássicos).
  Canais infantis ao vivo continuam em TV → Infantil/Animação, porque a programação deles mistura todas as épocas.
- **Clipes:** *Sob demanda* = categoria "Music videos" do Wikimedia Commons, onde cada arquivo tem licença livre
  revisada (mostra artista e licença, ex. "Depeche Mode · CC BY 3.0"); *Ao vivo* = canais de música/videoclipes
  do iptv-org (Brasil, EUA e mundo). Os canais de música saíram da aba TV e vieram para cá.
- O Internet Archive **não** é usado para clipes: lá há muitos vídeos comerciais marcados como "domínio público"
  por quem subiu, o que não passa no critério de fontes legais.

## TMDB (sua chave)
O TMDB é um banco de dados de filmes e séries: **não tem vídeo**. No Greedy ele serve para:
- **Detalhes** de filmes/séries sob demanda e de programas do guia: pôster, sinopse em PT-BR, nota, elenco,
  direção, trailer e **onde assistir** na sua região (BR, NL, US, CA, PT), com o botão "Assistir grátis" quando
  o título existe no acervo grátis do Greedy.
- **Descobrir** (em Filmes e Séries): em alta, grátis com anúncios na sua região, populares, mais bem avaliados
  e busca, marcando o que dá para ver **grátis no Greedy**.
- Pôsteres e notas na lista sob demanda; o WikiFlix já traz o ID do TMDB do próprio Wikidata.

**Fontes legais por serviço (watch providers, dados do JustWatch):** em Filmes/Séries → **Descobrir**, escolha
o **Serviço** (Netflix, Prime Video, Pluto TV, NPO Start, Globoplay… — a lista é a da sua região) e o **Tipo**
(Grátis, Grátis com anúncios, Assinatura, Aluguel, Compra). Em **Listas → TMDB → Meus serviços** marque os
streamings que você assina: eles ganham ⭐, viram o filtro "Meus serviços" e os detalhes avisam
"Disponível em um dos seus serviços". O botão "Ver todas as opções" abre a página de onde assistir do título.

Como ativar: crie uma conta em themoviedb.org → Configurações → API → copie a "Chave da API" (v3) ou o
"Token de leitura" (v4) → cole em **Listas → TMDB**. Na web a chave fica no navegador; no iPhone, no Keychain.
No GitHub, salve como secret `TMDB_API_KEY` para usar pôsteres do TMDB nas listas sob demanda.

Atribuição exigida (já incluída nos apps): logo do TMDB e o aviso "This product uses the TMDB API but is not
endorsed or certified by TMDB."; dados de onde assistir creditados ao JustWatch. Uso gratuito é para fins
não comerciais.

## Consistência dos links (a cada atualização)
Toda vez que qualquer lista é atualizada, cada link é testado e marcado: 🟢 respondendo, 🟡 bloqueio
geográfico / sem confirmação, 🔴 fora do ar, 🟣 inválido. O relatório (Listas → Consistência) mostra os
totais, duplicados e adultos removidos. Se não houver internet, o teste é adiado (nada é marcado como fora).
No navegador, links http numa página https não podem ser testados e ficam 🟡.

Filmes e séries são canais lineares gratuitos e públicos (FAST), classificados pelo iptv-org/database
nas categorias movies, series e classic. Conteúdo adulto (categoria xxx / is_nsfw) é sempre removido.
Tipos disponíveis: Filmes, Séries, Infantil, Animação, Esportes, Notícias, Documentários, Música,
Religioso, Clássicos, Comédia, Entretenimento, Culinária, Educação, Viagem e outros (30 categorias).

## Rotina diária
- **App (iPhone e web):** ao abrir, se passou mais de 20 h, baixa as listas de novo, reclassifica, testa os
  canais (iPhone), esconde os fora do ar e recarrega a grade. No iPhone também roda em segundo plano perto das 5h.
- **GitHub Actions (opcional e mais completo):** `.github/workflows/daily-refresh.yml` roda às 04:17 UTC:
  0. `tools/vod_export.py` → `greedy-filmes-vod.m3u`, `greedy-series-vod.m3u`, `greedy-wikiflix-vod.m3u`,
     `greedy-loc-vod.m3u` (abrem em qualquer player, ex. VLC)
  1. `tools/greedy_refresh.py --check` → `playlists/greedy-all.m3u`, `greedy-br.m3u`, `greedy-us.m3u`,
     `greedy-filmes.m3u`, `greedy-series.m3u`, `report.json`
  2. Grade do Brasil com iptv-org/epg (claro.com.br + vivoplay.com.br)
  3. `tools/epg_build.py` junta Brasil + EUA, deixa só os nossos canais e as próximas 48 h → `playlists/epg.xml(.gz)`
  Cole o link raw de `greedy-all.m3u` em "Feed próprio"; o app acha o `epg.xml.gz` na mesma pasta sozinho.

## Instalar no iPhone (precisa de Mac com Xcode)
1. `brew install xcodegen` e, nesta pasta, `xcodegen` → abre `GreedyIPTV.xcodeproj`
2. Target GreedyIPTV → Signing & Capabilities → Team: seu Apple ID
3. iPhone no cabo → ▶ Run. No iPhone: Ajustes → Geral → VPN e Gerenciamento de Dispositivo → confiar;
   e Ajustes → Privacidade e Segurança → Modo de Desenvolvedor
Apple ID gratuito: reinstalar a cada 7 dias. Apple Developer (US$ 99/ano): 1 ano + TestFlight.

## Limites
- Canais com [Geo-blocked] só funcionam no país de origem (há opção para escondê-los).
- O iPhone toca HLS (.m3u8) e MP4; para .ts puro use "Abrir no VLC".
- Na versão web, a grade dos EUA só carrega se o servidor dela permitir acesso pelo navegador.
