# Screenshot e video degli ordini

Per il README e la pagina di CurseForge, al rilascio degli ordini. Gli
screenshot li fa un comando; il video lo registri tu con OBS, tutto di seguito,
e i tempi morti li taglio io con ffmpeg (ci sono tutti e due su questa macchina).

## Screenshot

Una volta sola, prima di cominciare:

1. `deploy-beta.ps1 -Release -Shots` installa la build con il comando `/rrshots`
   (`local-tests/dev/Shots.lua`). Va nel TOC installato e mai in quello del
   repo, e il prossimo deploy senza `-Shots` lo toglie.
2. Chiudi WoW del tutto e riaprilo: il TOC è cambiato, e `/reload` non basta.

Poi, in gioco:

| dove | comando | scene |
|---|---|---|
| Kaedros, ovunque | `/rrshots` | recipe, mylist, picker, saved, history |
| Kaedros, alla cassetta | `/rrshots mailbox` | la lista accanto alla posta |
| Rhazelyn, con un ordine aperto | `/rrshots others` | For others |

- `/rrshots list` dice quali scene si possono fare lì e cosa manca alle altre.
  Per esempio, saved vuole una lista salvata e others un ordine ricevuto.
- La scena recipe cerca la prima ricetta della Craft list. Per sceglierne
  un'altra: `/rrshots recipe <nome>`.
- Ogni scena apre le finestre da sé, scatta e passa alla prossima, ogni 5
  secondi circa. Alla fine rimette tutto com'era, anche il formato degli
  screenshot, che durante il giro è PNG.
- Le finestre restano dove le hai messe. Lasciale in un punto dove ci stanno
  anche i menu, e senza finestre di altri addon sopra: il ritaglio prende tutto
  quello che c'è dentro il riquadro.
- Alla fine `/reload`: è lì che WoW scrive sul disco dove stavano le finestre.

Poi dimmelo: lancio `local-tests/dev/crop-shots.ps1`, che appaia ogni scatto al
suo file nella cartella Screenshots per l'ora e mette i ritagli in
`build/shots/`, uno per scena.

## Video

**Prima di registrare**
- Kaedros ha in borsa i materiali per **2 craft** di una ricetta che Rhazelyn sa
  fare. Due, così si vede il conteggio. Linen Bandage va bene: 2 Linen Cloth.
- La Craft list di Kaedros parte vuota (**Clear**, due clic) e senza ordini
  aperti: uno rimasto lì (SV3RNX, 27/12) si chiude con **Mark as received**.
- Tutti e due vicini alla stessa cassetta. Fra i tuoi personaggi la posta
  arriva subito: nello storico di stanotte gli ordini arrivano a Rhazelyn nello
  stesso minuto in cui partono.
- Chiudi le finestre degli altri addon e rimpicciolisci la chat.
- In OBS basta una scena con "Cattura gioco" su WoW, adattata allo schermo.
  Il 27/12 la base era giusta (2560x1440) ma l'uscita era 1280x720 con la
  qualità dello streaming, e i testi della finestra non si leggevano. Servono:
  - Impostazioni > Video > risoluzione di uscita (scalata): **1920x1080**;
  - Impostazioni > Uscita > Registrazione > qualità: **alta qualità, file
    medio** (non "come lo streaming").

**Registra tutto di seguito, senza fretta.** Il cambio di personaggio e le
attese li taglio io. Vengono circa 90 secondi.

| # | chi | cosa fai | cosa si deve vedere |
|---|---|---|---|
| 1 | Kaedros | Recipe Registry: cerca la ricetta e clicca **Order** accanto a Rhazelyn, due volte | si apre la Craft list con la riga per Rhazelyn, x2 |
| 2 | Kaedros | nella riga, il clic sull'artigiano: scrivi "rh" nella ricerca e scegli Rhazelyn | il selettore con la ricerca; sotto, i materiali con i colori |
| 3 | Kaedros | (facoltativo) **Lists**, un nome, **Save this list**; poi clic destro sulla lista | la lista salvata, aperta |
| 4 | Kaedros | apri la cassetta e clicca **Send** sulla riga | la Craft list accanto alla posta, la busta che parte, la riga in chat |
| - | | cambio personaggio | (lo taglio) |
| 5 | Rhazelyn | apri la cassetta | la busta presa da sola, "For others (1)", i materiali arrivati |
| 6 | Rhazelyn | **Craft** sulla riga (se il mestiere è chiuso, prima **Open ...**) | i due craft contati |
| 7 | Rhazelyn | **Mail result**, poi riapri la cassetta | la riga dice che parte alla prossima cassetta; riaperta, parte da sola |

Al passo 6 la finestra del mestiere chiude quella della posta: è il gioco, e
dal 27/12 l'addon lo sa. Per questo al passo 7 la busta parte alla riapertura e
non al clic.
| - | | cambio personaggio | (lo taglio) |
| 8 | Kaedros | apri la cassetta, poi la scheda **History** | il risultato arrivato, l'ordine che si chiude da solo, lo storico |

**Dopo.** Dimmi dove OBS ha salvato il file. Ne faccio:
- un MP4 tagliato, con la **chat e le borse sfocate** e comunque l'**oro**
  nascosto ovunque si veda: borse, Auctionator, scheda d'invio della posta
  (l'utente, 27/12). Per questo durante la registrazione le finestre non si
  spostano: i riquadri da sfocare restano fissi, uno schema per personaggio;
- una GIF corta dei passi 1, 4 e 6, per il README.

Per la pagina di CurseForge, per quanto ne so, un video va incorporato da
YouTube: da verificare quando ci arriviamo.
