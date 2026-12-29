# Ordini di craft su Forever: analisi e disegno

Stato: proposta del 19/12/2026, rivista il 20/12. Serve a decidere la strada e
quanto recuperare dal vecchio ramo `feature/craft-orders-mail-assistant`.

**Fase 1 scritta il 21/12** sul ramo `feat/forever-orders`, da provare in gioco:
la lista della spesa (§4.2), in `Orders/ShoppingPlanner.lua`,
`Orders/ShoppingList.lua` e `UI/ShoppingListFrame.lua`, con lo spec
`shopping_list_spec.lua`. Provata il 21/12: quantità, Auctionator e stringa
per TSM funzionano.

**Fase 2 cominciata il 21/12**, in tre parti, ciascuna con il suo commit:
1. la logica pura: marcatore (`Orders/MailCodec.lua`), stati
   (`Orders/OrderStates.lua`), pile e buste (`Orders/MailPlan.lua`), archivio e
   coda (`Orders/OrderStore.lua`), con lo spec `orders_spec.lua`. **Fatta.**
2. la spedizione automatica e la finestrella alla cassetta: testo delle buste
   (`Orders/MailCompose.lua`), coda (`Orders/MailSend.lua`), dialogo del nuovo
   ordine (`UI/OrderDialog.lua`, tolto il 26/12, punto 11), finestrella alla cassetta (era
   `UI/OrdersMailWindow.lua`, dal 23/12 dentro `UI/OrdersFrame.lua`, §4.4),
   finestra degli ordini (`UI/OrdersFrame.lua`),
   con lo spec `orders_mail_spec.lua`. **Fatta**, da provare in gioco;
3. la lettura della cassetta, i Ricevuti, il rifiuto e la restituzione:
   `Orders/MailScan.lua` legge le buste il cui oggetto comincia con "Craft
   order", e `OrderStore:RecordMail` le registra sui due lati (ordine nuovo,
   materiali arrivati o diversi da come promessi, consegnato, restituito);
   scheda Received in `UI/OrdersFrame.lua`, con Accept, Refuse (con conferma) e
   Done. Spec in `orders_mail_spec.lua`, con due giocatori e un ufficio postale
   finto che consegna davvero le buste dall'uno all'altro. **Fatta**, da
   provare in gioco.

**Deciso scrivendo la parte 3:**
- Ogni busta conta una volta: resta in cassetta finché non la si svuota, e ogni
  apertura la rilegge. L'ordine ricevuto ha la chiave `in:<mittente>:<id>`, le
  buste di materiali si segnano per numero, le consegne e le restituzioni pure.
- Leggere il testo segna la busta come letta: lo si fa solo per le buste
  d'ordine, la posta normale resta com'è. Le buste tornate indietro (le mie,
  scadute o respinte) si saltano.
- Una busta con oggetti in più, o non promessi, non blocca niente per sempre:
  l'ordine resta "Request received" con l'avviso in rosso, l'artigiano lo
  accetta così com'è (Accept) o lo rifiuta.
- **Open All.** Quello di Blizzard prende gli allegati di tutte le buste (tranne
  GM e contrassegno), uno ogni 0,15 s, con `TakeInboxItem`, e le lascia in
  cassetta vuote; si ferma a borse piene. Per leggere le buste d'ordine prima
  che si svuotino, `MailScan` si aggancia a `C_Mail.SetOpeningAll`, che Open All
  chiama prima del primo oggetto, e a `TakeInboxItem` e `AutoLootMailItem`, che
  usano anche il clic a mano e gli addon della posta. Una busta trovata già
  vuota, o vuota a metà, vale per quello che dice il suo elenco (`i=` nel
  marcatore, e la riga "In this mail" nel testo), segnata come non controllata:
  che manchino oggetti non dice niente, li può aver presi chiunque. L'avviso
  rosso resta per gli oggetti in più, che nessun Open All spiega.
- Mentre Open All lavora la coda non parte, e se parte mentre la coda lavora la
  coda si ferma: gli oggetti presi finiscono nelle borse da cui si allega.
- **Una busta già consegnata al server non si ferma più.** Uno stop (Stop,
  cassetta chiusa, Open All) arrivato mentre la coda aspetta l'esito viene
  rimandato: si aspetta l'esito con le regole di sempre, la busta si segna, e lo
  stop vale subito dopo. Prima la busta restava "da spedire": con altri
  materiali uguali in borsa sarebbe ripartita, senza restava ferma con un falso
  "mancano materiali"
- Rifiutare rimanda quello che è arrivato, dalle borse: i materiali vanno prima
  presi dalla cassetta. Con niente arrivato parte una busta di solo testo.
- Per il committente un rifiuto chiude anche quello che non è ancora partito
  (le ultime buste di un ordine diviso): per questo `queued` può passare a
  `returned`.

**Tolto il 21/12, dopo la parte 3: il giro separato della richiesta.** C'era una
casella "solo richiesta, materiali dopo", con lo stato `onhold`, i materiali
fermi in coda e un bottone "Send materials". Tolta perché il sì dell'artigiano
passava comunque dalla chat, quindi la busta di richiesta era un sussurro più
lento; per chiedere prima c'è già il bottone Ask accanto all'artigiano, e un
rifiuto costa solo il viaggio di ritorno dei materiali. Ora l'ordine parte in un
giro solo; una busta di sola richiesta parte solo quando i materiali li mette
tutti l'artigiano. Il campo `m` del marcatore è uscito con lei.
- Lato artigiano si chiude anche a mano (Done) da Request received, Materials
  arrived e In progress: un ordine consegnato con uno scambio non passa dalla
  posta.
- Una busta che fa saltare la lettura si salta e finisce nel log; le altre si
  leggono lo stesso.
- **Materiali vincolati** (vincolo alla raccolta o di missione): li mette sempre
  l'artigiano, il dialogo non lascia cambiarlo, la busta li elenca in "From your
  side" e nel campo `c`; la coda non allega mai una pila vincolata. Di un
  oggetto che il client non conosce ancora il vincolo non si sa: il dialogo lo
  chiede al server, si rifà quando arriva, e fino ad allora "Queue order" resta
  spento, perché "presumo di no" lo farebbe spedire a chi non può.

**Fase 3 (F10-F12), scritta il 21/12, da provare in gioco.** Con lei è
entrato un bottone che il disegno non aveva, chiesto in corsa: **"Craft next"**.
- **Craft next** (`Orders/Crafting.lua`, `UI/CraftButton.lua`), nella lista
  della spesa e in fondo alla scheda Received: il prossimo craft che si può fare
  adesso, lanciato con `C_TradeSkillUI.CraftRecipe(spell, volte)`, senza
  cercare la ricetta nella finestra di Blizzard. Prima gli ordini ricevuti, dal
  più vecchio, poi la lista. Volte = il minimo fra quelle che mancano e
  `GetCraftableCount`. Un clic per ricetta, come "Craft Next" di TSM.
- **Il mestiere chiuso si apre dal bottone.** Su Forever nemmeno TSM apre un
  mestiere da codice (`TradeSkill.OpenUI` asserisce `not IsForever()`): usa un
  bottone protetto che lancia lo spell del mestiere per nome. Facciamo lo
  stesso, con Mining che si apre come Smelting (2656). Il gemello protetto non
  è figlio della finestra e non è ancorato a lei, perché renderebbe protetta la
  finestra e non si chiuderebbe più in combattimento: sta su `UIParent`, alle
  coordinate del bottone, si nasconde a `PLAYER_REGEN_DISABLED` e quando la
  finestra si chiude o si sposta.
- **Conteggio** da `UNIT_SPELLCAST_SUCCEEDED`, non da
  `TRADE_SKILL_ITEM_CRAFTED_RESULT`, che non dice la ricetta. Un craft lanciato
  dal bottone va a chi l'ha chiesto (la voce della lista scende, a zero esce;
  l'ordine conta un pezzo). Uno lanciato dalla finestra di Blizzard va
  all'ordine ricevuto più vecchio che ne ha bisogno, **la lista non la tocca**:
  chi la tiene per farsi fare le cose da un altro non deve vedersela svuotare
  dai propri craft. Un'interruzione o la chiusura del mestiere chiudono il
  giro del bottone.
- **Incantamenti:** il bottone non li lancia, li sceglie nella finestra del
  mestiere (`OpenRecipe`): vanno su un oggetto, che si sceglie lì.
- **Consegna (F10):** "Deliver" mette in coda una busta `dlv` con l'oggetto di
  ogni ricetta × craft ordinati × la resa minima; se in borsa ce n'è meno dice
  quanti mancano, il di più resta all'artigiano. Si consegna anche da Request
  received, senza craft visti dall'addon (fatti prima, o altrove). Partita
  l'ultima busta, l'ordine è `shipped`. Un rifiuto toglie dalla coda una
  consegna non ancora partita.
- **Di persona (F11):** casella nel dialogo, campo `d=t` nel marcatore;
  obbligatoria quando una ricetta non produce un oggetto (incantamenti).
  L'artigiano chiude con "Handed over", il committente con "Received".
- **A un alt (F12):** "Deliver to" nel dialogo, campo `t` nel marcatore. Gli
  alt sono i personaggi dell'account che hanno aperto il gioco con l'addon
  (l'archivio degli ordini è dell'account, ognuno ci lascia nome, reame e
  fazione), filtrati per reame e fazione: niente Syndicator né TSM. La coda
  dell'artigiano spedisce a quell'alt anche se non è nel registro, perché l'ha
  scelto un committente che lo è. Se l'alt è sullo stesso account, alla sua
  cassetta l'ordine diventa `delivered` da solo; altrimenti il committente usa
  "Received".
- Sostituisce "Done" fra le azioni di un ordine in lavorazione: [Craft]
  [Deliver] [Refuse], [Deliver] [Handed over] [Refuse] a craft finiti, [Craft]
  [Handed over] [Refuse] di persona; con un avviso sui materiali solo [Accept]
  [Refuse], si decide prima.

**Cambiato scrivendo la parte 2:** gli ordini non sono una scheda della finestra
principale ma una finestra loro, "Craft orders" (bottone "Orders" nella barra
del titolo, `/rr orders`), per gli stessi motivi della lista della spesa (§4.2).
Un ordine si crea con "Order" accanto a un artigiano nel dettaglio della
ricetta, o accanto a una ricetta nella lista della spesa.

**Lista e ordini, deciso il 23/12 in prova:** "Order" nel dettaglio mette la
ricetta in lista se non c'è, poi apre il dialogo; aprire un ordine senza
vederlo in lista non era intuitivo. Quando l'ultima busta dell'ordine parte
(`queued` → `sent`) la voce scende dei craft ordinati e a zero esce, una volta
sola per ordine (`listSettled`). All'invio e non alla coda: fino alla cassetta
i materiali da mandare devono essere in borsa, ed è la lista a dire quali
mancano. Un ordine annullato prima di partire non tocca la lista.

**Una lista sola, con l'artigiano sulla riga, deciso il 23/12 dopo la prova.**
Lista, dialogo e "Craft orders" erano tre posti per una sola intenzione,
"voglio questo craft", e in prova confondevano anche chi li aveva pensati. In
più mancava il craft per sé seguito come un ordine. Si passa a:

- **una finestra, "Craft list"**, con due schede: *My list* (quello che voglio
  fare o farmi fare) e *For others* (gli ordini ricevuti, l'attuale Received).
  Si apre all'asta, per i materiali, e alla cassetta, per Send;
- **ogni riga ha un artigiano**: io (il craft per sé), un compagno di gilda, o
  nessuno (solo spesa, o ferma). "+ List" sta accanto al mio nome fra gli
  artigiani e mette me; "Order" accanto a un nome mette quel nome, senza
  dialogo. Fino al 23/12 "+ List" stava nell'intestazione del dettaglio e, se
  la ricetta non la conoscevo, lasciava la riga senza artigiano: l'utente
  cercava il craft per sé dove stanno Order e Ask, e lì è finito. L'artigiano si cambia dalla tendina della riga. Fino al 26/12 c'era anche
  "Details…", il vecchio dialogo, per chi mette quali materiali e la consegna
  a un alt: ora i materiali si scelgono nella colonna By e la consegna
  dall'intestazione della ricetta (punto 11);
- **lo stato della riga** dice cosa manca: materiali da comprare, pronta per la
  cassetta, scegliere l'artigiano;
- **l'ordine nasce al Send**, non prima. Alla cassetta Send prende le righe con
  un artigiano della gilda e i materiali in borsa, le raggruppa per artigiano
  (e consegna e modo) e crea un ordine per gruppo, diviso da solo se non sta in
  una busta; le righe diventano ordini ed escono dalla lista. Le altre restano
  con il motivo. N artigiani in lista possono dare M ordini, anche più di uno
  per artigiano in giorni diversi. **Cambiato il 27/12:** il Send in fondo non
  prende più le righe. Con un ordine pronto e non ancora voluto, un Send per
  spedire altro lo mandava via lo stesso (l'utente: "il rischio è che uno ha un
  ordine pending e per errore invia mats per altra roba"). Ogni riga di un
  compagno ha il suo Send al posto di Craft, acceso alla cassetta con la riga
  pronta, e spedisce lei sola (`MailSend:SendRow`); il Send in fondo spedisce
  la coda: consegne, restituzioni, buste rimaste a metà. Anche "Send on open"
  non tocca più le righe;
- **la coda parte da sola alla cassetta** (cambiato il 27/12). "Send on open"
  era spento perché la coda prendeva le righe, e aprendo la cassetta un ordine
  partiva con i materiali che si stavano raccogliendo per una richiesta più
  urgente. Senza le righe nella coda resta solo ciò che si è già deciso con un
  clic: Mail result o Refuse lontano dalla cassetta, il resto di un invio
  fermato a metà. L'opzione è accesa di base, e il Send in fondo si vede solo
  quando serve: "Send waiting (N)" con qualcosa in coda, Stop durante l'invio,
  nascosto altrimenti. Prima era un Send sempre lì e quasi sempre spento, e non
  si capiva a cosa servisse;
- **gli ordini partiti restano in My list** come righe con lo stato della posta,
  fino alla chiusura: la scheda Sent non serve più. Un ordine annullato prima
  che partano oggetti torna in lista come righe, con lo stesso artigiano;
- Craft next prende le righe mie e quelle senza artigiano che conosco.

Questo sostituisce il paragrafo precedente (`listSettled` non serve più: le
righe escono quando diventano ordini).

**Il lato dell'artigiano, deciso lo stesso giorno.** Dalla prima busta vera
sono venute due cose: i materiali si prendevano ancora a mano, e "Open First
Aid" non si poteva cliccare.

- **Gli allegati delle buste d'ordine si prendono da soli** alla cassetta, come
  fa Open All di Blizzard: `TakeInboxItem` da un timer, uno ogni 0,15 s,
  fermandosi a borse piene. Il codice di Blizzard lo fa senza un clic per
  oggetto, quindi un addon può. Solo buste d'ordine con il marcatore giusto, non
  in contrassegno e non dei GM: la posta normale resta com'è. Le buste restano
  in cassetta, perché il loro testo serve. Mentre prende, Send aspetta
  (`taking`), e con l'invio automatico parte quando ha finito. Si spegne nelle
  opzioni (`orders.takeMaterials`, acceso di default);
- **un Craft per riga**, sulle righe mie in *My list* e su ogni ordine in *For
  others*, al posto del solo Craft next: mette in coda gli N craft di quella
  riga. Aprire la professione resta un clic, perché è un'azione protetta e il
  client non la apre da un timer, ma da lì lo stesso bottone crafta. Il bottone
  sicuro è uno solo, condiviso: si posa sul bottone sotto il mouse quando
  serve aprire la professione. Così non dipende da dove stava la finestra
  quando si è aperta, che era il guasto di "Open First Aid". Il gemello sta
  uno strato sopra il bottone su cui si posa: provato in gioco il 26/12, apre
  First Aid.

**Cosa cambia nella revisione del 20/12:**
- su Forever non ci sono procs, quindi la consegna si semplifica;
- l'invio della posta diventa automatico;
- TSM è stato letto dalle sue sorgenti.

Le cose verificate sono indicate come tali. Quelle da provare in gioco sono
nel §8.

## 0. In breve

1. **Un addon solo.** Gli ordini diventano un modulo di `RecipeRegistry_Forever`
   e si possono spegnere dalle opzioni.
   - Reagenti, artigiani, prezzi e schede sono già lì.
   - Il vecchio addon separato aveva bisogno di un'API pubblica e di un file solo
     per agganciare le schede. Con un addon solo non servono più.
2. **Si parte dalla lista della spesa.** È il "tracking" della ricetta, con le
   quantità e al netto di quello che hai già. Resta tutto in locale, senza posta e
   senza sync, e serve anche a chi crafta per sé.
3. **All'asta ci si appoggia ad Auctionator e a TSM, senza sostituirli.**
   - **Auctionator:** ha un'API che lancia la ricerca con le quantità.
   - **TSM:** non ha un'API per lanciare ricerche, ma accetta una stringa con
     oggetti e quantità da incollare. Inoltre dà i conteggi degli alt e i prezzi.
   - **Senza nessuno dei due:** resta la ricerca di Blizzard.
4. **La posta trasporta l'ordine.** Ogni busta porta un marcatore che l'addon di
   chi la riceve riconosce.
   - Nella prima versione gli ordini non si replicano in gilda.
   - Il vecchio protocollo a eventi (circa 1250 righe) resta nel cassetto.
5. **La posta parte da sola.**
   - Con la cassetta aperta, un clic spedisce tutte le buste pronte: le pile si
     dividono, gli allegati si mettono, ogni busta si spedisce e si passa alla
     successiva quando arriva l'esito.
   - TSM fa già esattamente questo su Forever, quindi si può fare.
   - Ci sono dei paletti, nel §3.7.

## 1. Cosa c'è oggi su Forever (verificato)

### Client 1.60.1.71542 (codice UI di Blizzard, mirror Gethe ramo `forever`)

- **Finestra professioni.** Su Forever carica la variante "Camelot", che non ha
  la scheda ordini: gli ordini di craft nativi di retail non esistono. Auctionator
  stesso salta quella pagina quando gira su Forever. Non c'è niente da imitare né
  con cui competere.
- **Tracking delle ricette.** C'è (`C_TradeSkillUI.SetRecipeTracked`,
  `GetRecipesTracked`, la sezione professioni nell'objective tracker). Copre però
  solo le ricette della propria finestra professioni, una volta per ricetta e
  senza quantità.
- **Asta.** È quella moderna (`Blizzard_AuctionHouseUI`). La barra di ricerca
  espone `SetSearchText` e `StartSearch`.
- **Posta.** È la `MailFrame` classica:
  - 12 allegati per busta;
  - oggetto di 64 caratteri;
  - testo di 500 caratteri;
  - il costo di spedizione si legge con `GetSendMailPrice()`.

  Il limite dei 500 caratteri decide il formato del marcatore (§3.4).
- **Craft.** L'evento `TRADE_SKILL_ITEM_CRAFTED_RESULT` porta `itemID` e
  `quantity`. Su Forever non ci sono procs, quindi ogni craft produce la quantità
  della ricetta e contare i craft basta.

### Auctionator 360 (installato)

- **Su Forever carica il codice mainline, con i suoi due bottoni:**
  - **"Search" nella finestra della ricetta:** reagenti × quantità.
  - **Bottone nel tracker:** reagenti delle ricette tracciate, sommati, una
    copia per ricetta.
- **API pubblica v1:**
  - `MultiSearchAdvanced(callerID, termini)`, con termini `{searchString,
    isExact, quantity}`. Vuole l'asta aperta e mostra i risultati nella sua
    scheda Shopping.
  - `CreateShoppingList(callerID, nome, stringhe)`: lista salvata, che si può
    preparare anche lontano dall'asta.
  - `ConvertToSearchString`: mette la quantità nella stringa della lista.
  - `GetAuctionPriceByItemID`: la usa già `Market.lua`.
- **Cosa manca ai suoi bottoni,** cioè il motivo per farne uno nostro:
  - non conoscono le ricette che il personaggio non sa fare, che è proprio il
    caso di chi chiede un craft;
  - non sottraggono quello che hai;
  - non espandono i reagenti craftabili;
  - non contano più copie della stessa ricetta.

### TSM 4.15.14 (installato il 20/12, letto dalle sorgenti)

- **Supporta Forever ufficialmente.** Il TOC dichiara 16001 e il codice ha rami
  `IsForever()` dedicati.
- **`TSM_API` non ha funzioni per lanciare una ricerca all'asta, creare una lista
  o un gruppo, o mettere qualcosa in coda di craft.** È tutta in sola lettura:
  - **inventario:** `GetPlayerTotals(itemString)` restituisce borse, banca e
    posta del personaggio, gli alt e le aste; poi `GetBagQuantity`,
    `GetBankQuantity`, `GetMailQuantity` per personaggio e `GetGuildTotal`;
  - **prezzi:** `GetCustomPriceValue`, già usata da `Market.lua`;
  - **coda di craft:** `CraftingQueueIterator`,
    `GetCraftingQueueItemMaterials`, in sola lettura;
  - **interfaccia:** `IsUIVisible("AUCTION" | "MAILING" | "CRAFTING" |
    "VENDORING")`.
- **Il campo di ricerca Shopping accetta più ricerche separate da `;`.** Ognuna
  può essere un oggetto con quantità: `i:13464/x28;i:13465/x20`. È verificato
  sul parser (`ItemFilter`, `^x(%d+)$`; `FilterSearch` divide sul `;`). Una
  stringa così si genera e si incolla, e questa è la strada verso TSM.
- **TSM spedisce la posta da solo.** Da un thread divide le pile, allega
  (`PickupContainerItem` + `ClickSendMailItemButton`), chiama `SendMail`, aspetta
  `MAIL_SUCCESS` o `MAIL_FAILED` e passa alla busta dopo. È la prova che
  l'invio automatico su Forever si può fare.
- **TSM sposta fuori dallo schermo le finestre di Blizzard** di asta, posta e
  professioni, e mostra le sue. Le finestre restano "aperte" per il gioco ma non
  si vedono. Due conseguenze:
  - un pannello agganciato a quelle finestre sparisce con loro, quindi le nostre
    finestre devono essere libere (§4);
  - con l'asta di TSM a schermo, anche i risultati di Auctionator finiscono fuori
    schermo, e lì serve la stringa per TSM.

### Syndicator 295 (installato; è di plusmouse come Auctionator e lo usa Baganator)

- `Syndicator.API.GetInventoryInfoByItemID(itemID, stessoReame, stessaFazione)`
  dà, per ogni personaggio, le quantità in borse, banca, posta, equipaggiamento e
  aste, più quelle delle gilde.

Per i conteggi degli alt ci sono quindi due fonti: Syndicator o TSM, quella che
c'è. Senza nessuna delle due si conta solo il personaggio collegato.

Dal 23/12 conta solo la borsa (borsa dei reagenti compresa): "To get" e l'"ok"
guardano quella, come lo stato delle righe. Banca e alt si mostrano, nelle
colonne Bank e Alts, e non si contano: quello che sta lì non si spedisce e non
si crafta finché non arriva in borsa, e contarlo dava "ok" a righe che non lo
erano. Le colonne servono a sapere, prima di comprare, che basta passare in
banca o fare un trasferimento. Una riga coperta si colora tutta di verde.

### RecipeRegistry_Forever

- **Reagenti:** 2521 ricette, dal datamining. Bastano anche per le ricette che il
  personaggio non conosce.
- **`Data:GetRecipeDisplayInfo`, `Data:GetRecipeCrafters`:** reagenti, prodotto,
  chi la sa fare, chi è online.
- **`Market.lua`:** prezzi da Auctionator e TSM, prezzo del venditore, costo dei
  materiali, margine.
- **`MAIN_TAB_DEFINITIONS`:** una scheda in più è una riga della tabella più la
  sua vista.
- **Server di Forever:** scartano i sussurri addon mandati a raffica (dalla
  0.1.6). Ogni traffico in più va distanziato.

## 2. Il problema, dai due lati

**Committente.** "Voglio 2 Flask of Supreme Power, le fa Tizio."
- Deve sapere cosa serve, cosa ha già (anche sugli alt) e cosa comprare.
- Deve comprarlo senza ricopiare liste.
- Deve spedirlo a Tizio.
- Vuole sapere quando i materiali sono arrivati e quando torna il flask.

**Per sé.** "Devo fare 20 Runecloth Bag." È lo stesso calcolo, senza posta. È il
caso più frequente, e da solo giustifica la fase 1.

**Artigiano.** Arrivano tre buste da Caio.
- Deve capire per cosa sono e quante volte craftare.
- Deve sapere se manca qualcosa e a chi rimandare.
- Deve spedire i pezzi dell'ordine, non la sua scorta dello stesso oggetto.
- Deve ricordarsi chi aspetta cosa.

**Incantamenti e lavori sull'oggetto.** Si fanno di persona, con lo scambio. La
posta serve al più per i materiali.

## 3. Architettura

### 3.1 Un addon solo, con i confini di due

Il modulo vive in `RecipeRegistry_Forever/Orders/` (logica) e
`RecipeRegistry_Forever/UI/Orders*.lua` (viste).

| confine | come |
|---|---|
| **dati** | una SavedVariables propria, `RecipeRegistryOrdersDB`. Un ordine rotto non tocca i dati delle ricette, e gli ordini si possono azzerare da soli. |
| **sync** | nessun contatto con fingerprint, blocchi o HELLO delle ricette. Gli eventuali avvisi diretti (§3.5) avranno un prefisso loro. |
| **interruttore** | con l'opzione spenta il modulo non registra eventi, non tocca la posta e non mostra la scheda. |

### 3.2 Moduli

| modulo | ruolo | usa |
|---|---|---|
| `Orders/ShoppingPlanner.lua` (fatto) | il conto, senza chiamate al gioco: ricette × craft → materiali, mancanti, termini per Auctionator, stringa per TSM, costo | puro Lua |
| `Orders/ShoppingList.lua` (fatto) | la lista e la sua memoria, l'inventario (il personaggio, gli alt con Syndicator o TSM), la ricerca all'asta, gli import | `Data`, `Market`, Syndicator, `TSM_API`, Auctionator (opzionali) |
| `Orders/OrderStore.lua` (fatto) | ordini, coda dei lavori da spedire, schema, pulizia dei chiusi | `MailCodec`, `OrderStates` |
| `Orders/MailCodec.lua` (fatto) | marcatore: scrittura, lettura, controllo; testo e oggetto entro i limiti | puro Lua |
| `Orders/MailPlan.lua` (fatto) | quali pile allegare e in quante buste, dalle borse vere | puro Lua |
| `Orders/MailCompose.lua` (fatto) | oggetto e testo delle buste, per le persone, con il marcatore in fondo | `MailCodec` |
| `Orders/MailSend.lua` (fatto) | spedizione automatica: divide le pile, allega, spedisce, aspetta l'esito, passa alla busta dopo | API della posta, `MailPlan` |
| `Orders/MailScan.lua` (fatto) | cassetta: riconosce le buste d'ordine e le passa all'archivio, risolve il mittente in un membro | API della posta, `MailCodec`, `OrderStore` |
| `Orders/OrderStates.lua` (fatto) | stati, transizioni, etichette | puro Lua |
| `Orders/Crafting.lua` (fatto) | "Craft next": il prossimo craft da lista e ordini, il conto dei craft, cosa consegnare | `C_TradeSkillUI`, `UNIT_SPELLCAST_SUCCEEDED` |
| `UI/CraftButton.lua` (fatto) | il bottone "Craft next" e il suo gemello protetto che apre il mestiere | `SecureActionButtonTemplate` |
| `Orders/OrderAsk.lua` (scritto il 28/12) | Ask: gli ordini chiesti con un sussurro dell'addon, di qualunque craft, e le risposte (punti 22 e 24) | AceComm su un prefisso suo (`RRASK`, `RRDEVASK` in dev), la coda dei sussurri del sync, `OrderStore` |
| `Orders/TradeFill.lua` (scritto il 28/12) | lo scambio si riempie da solo, in più riprese se serve: i materiali a chi ha accettato (punto 23), i pezzi finiti a chi ha ordinato, e il conto degli incantamenti (punto 24) | API dello scambio, `MailPlan`, le borse di `MailSend`, `OrderAsk`, `Crafting` |
| `UI/TradeBar.lua` (scritto il 28/12) | la striscia sotto la finestra di scambio: cosa è entrato, cosa resta, cosa manca | `TradeFill` |
| `UI/OrderAlert.lua` (scritto il 28/12) | la finestrella di chi riceve una richiesta (Accept, Decline, Later), i suoni e le righe in chat | `OrderAsk`, `OrdersFrame` |
| `UI/ShoppingListFrame.lua` (fatto) | la lista della spesa: finestra libera, che si apre anche con l'asta | |
| `UI/OrdersFrame.lua` (fatto) | la scheda For others della finestra "Craft list", e in fondo la coda delle buste con Send: si apre anche con la cassetta (§4.4); era una finestra a sé fino al 23/12 | |
| `UI/OrderHistory.lua` (fatto) | la scheda History: gli ultimi 50 ordini chiusi o annullati, in sola lettura (punto 11) | `OrderStore` |
| `UI/OrderDialog.lua` (tolto il 26/12) | era il dialogo del nuovo ordine, poi "Details…"; quello che faceva sta nella colonna By e nel menu della consegna | |

La lista e la finestra degli ordini si aprono con gli eventi dell'asta e della posta, e non si
agganciano ai frame di Blizzard. Così si vedono anche quando TSM ha sostituito
quei frame. In più, ogni aggancio in meno a un frame di Blizzard è un punto in
meno da rivedere quando il client cambia.

I moduli di logica non toccano frame. Le spec di planner, marcatore, macchina a
stati e coda di spedizione girano nell'harness di Forever come le 16 di oggi.

### 3.3 Modello dati

```lua
RecipeRegistryOrdersDB = {
  schemaVersion = 1,
  list = {                                   -- lista della spesa, per account
    { recipeKey = 17635, qty = 2, crafter = "Tizio-Reame" or nil, addedAt = t },
  },
  expand = { [itemID] = "craft" | "buy" },   -- scelta sui reagenti craftabili
  orders = {
    ["k3f9"] = {
      id = "k3f9",                -- corto: finisce nel marcatore
      side = "out" | "in",        -- l'ho chiesto io / lo devo fare io
      requester = "Caio-Reame", crafter = "Tizio-Reame",
      recipient = "Caio-Reame",   -- chi riceve il prodotto (un alt, F11)
      lines = { { recipeKey = 17635, qty = 2 } },
      supply = { [itemID] = "requester" | "crafter" },
      mode = "mail" | "trade",
      status = "...",             -- §3.6
      batches = { { kind = "mat", n = 1, of = 2, items = { [itemID] = count },
                    sentAt = nil, seenAt = nil } },
      crafted = 0,                -- dal CraftLog
      history = { { at = t, what = "..." } },
      createdAt = t, closedAt = nil,
    },
  },
  outbox = { },                   -- buste pronte da spedire, in ordine (§3.7)
  templates = { },                -- fase 4
}
```

Spariscono l'event log con `producer` e `seq`, il reducer e le tombstone del
vecchio ramo. Ogni lato tiene la sua copia e la aggiorna da quello che vede
arrivare in posta.

### 3.4 Il marcatore nella busta

Il testo ha 500 caratteri. Il marcatore va sull'ultima riga, in un formato
compatto che si legge senza `loadstring`:

```
RR1;o=k3f9;k=mat;r=13510x2;b=1/2;i=13464x60,13465x20,13468x2;c=8925;h=5c1e
```

**Il separatore è il punto e virgola** (cambiato scrivendo il codec, 21/12). La
prima versione usava la barra verticale, ma nei testi di WoW la barra è il
carattere di escape e `|h` apre un link: una busta con `|h=5c1e` rischiava di
essere mostrata storta, o rifiutata dal server come link malformato. Il vecchio
ramo la evitava già, con recinzioni e graffe.

| campo | cosa |
|---|---|
| `RR1` | versione del formato |
| `o` | id dell'ordine |
| `k` | tipo: `req` richiesta, `mat` materiali, `dlv` consegna, `ret` restituzione |
| `r` | ricette (chiave del registro, anche negativa) e craft; chi riceve ricostruisce i reagenti dal proprio database |
| `b` | busta n di N fra quelle con oggetti; `0/0` su una richiesta |
| `i` | oggetti promessi in questa busta |
| `c` | reagenti che mette l'artigiano (F18), se ce ne sono |
| `t` | a chi va il risultato, se non a chi ordina (F12); senza `;`, `=`, `|`, `,` |
| `d` | `t` = consegna di persona, con uno scambio (F11); senza, per posta |
| `h` | controllo contro un testo rovinato (Adler a 16 bit); non è una firma |

Ogni busta porta `r`, quindi l'artigiano può aprire l'ordine da qualunque busta
gli arrivi per prima, anche se le buste di un ordine diviso arrivano in ordine
sparso.

Il testo per le persone si taglia, il marcatore mai, e il taglio cade fra un
carattere e l'altro (un nome accentato prende due byte).

**Cambiato il 27/12:** il taglio in coda bastava già a un ordine di quattro
ricette con otto materiali per perdere l'ultima riga, che era a chi mandare il
risultato. Misurato: con 8 ricette, 12 allegati e un alt il marcatore prende
fino a ~360 dei 500 caratteri, e alla lettera ne restano meno di 80. A chi ha
l'addon non manca niente, perché legge il marcatore; ma la busta la legge anche
chi non ce l'ha, o ha una versione senza ordini. Ora le righe vanno in ordine
d'importanza (ricette, a chi mandare il risultato, cosa mette l'artigiano, i
materiali, "Thanks!") e il testo si accorcia per gradi prima di arrivare al
taglio: prima i materiali perdono l'elenco, che la busta mostra già negli
allegati ("All the materials are in this mail."), poi le ricette si nominano
una in meno alla volta ("... and 4 more"). Il limite del client è
`letters="500"` su `SendMailBodyEditBox`, in caratteri; noi contiamo byte, quindi
stiamo sotto.

Sopra il marcatore c'è il testo per le persone, nella lingua di chi spedisce:

```
Ciao Tizio, ti chiedo 2x Flask of Supreme Power.
In questa busta (1 di 2): 60 Dreamfoil, 20 Mountain Silversage, 2 Black Lotus.
Rimandali a Caio. Grazie!
RR1|o=k3f9|k=mat|r=17635x2|b=1/2|i=13464x60,13465x20,13468x2|h=5c1e
```

Chi non ha l'addon legge il testo e ignora l'ultima riga.

**Cambiato il 26/12:** a chi non è tecnico quella riga in fondo sembrava un
errore. Una busta di WoW ha solo oggetto e testo, e il gioco mostra il testo
così com'è (`OpenMailBodyText:SetText(testo, true)`, senza markup), quindi i
dati non si possono nascondere nella busta. Allora:

- fra la lettera e il marcatore ci sono una riga vuota e un'etichetta, sempre
  la stessa: "(Recipe Registry reads the line below. You can ignore it.)"
  (`Codec.FOOTER`);
- chi ha l'addon non vede né l'una né l'altro: dopo `OpenMailFrame:Update()`
  l'addon riscrive il testo della busta aperta senza le due righe
  (`MailScan:CleanOpenMail`, `Codec.HumanText`). La busta vera resta com'è;
- l'id è un codice di sei lettere e cifre maiuscole, senza I, L, O, 0 e 1, e
  le persone lo leggono con il cancelletto: "Craft order #K7Q2MD: 2x Flask of
  the Titans". Gli id di prima, quattro minuscole, restano validi, e
  l'oggetto si riconosce con o senza cancelletto.

**Controlli alla lettura** (dal vecchio §7.4, ridotti a tre):
- il mittente è quello atteso;
- gli allegati sono quelli promessi;
- il numero della busta (n di N) torna con l'ordine.

Se un controllo fallisce, l'ordine non avanza da solo: compare un avviso con
quello che manca e due azioni, "accetta lo stesso" e "rimanda indietro".

### 3.5 Trasporto: tre livelli, si parte dal primo

| livello | cosa dà | cosa costa |
|---|---|---|
| **A. Solo posta** (v1) | Funziona anche se i due non sono mai online insieme. Una busta di sola richiesta avvisa l'artigiano prima di comprare. | Nessun protocollo nuovo. Il committente sa dell'arrivo solo quando torna qualcosa. |
| **B. Avvisi diretti** (fase 4) | Con entrambi online: "ricevuto", "in lavorazione 3/5", "spedito". Un sussurro corto per cambio di stato. **Dal 28/12 solo per gli ordini chiesti con Ask** (punto 22): quelli per posta restano al livello A. | Un prefisso e pochi messaggi distanziati. Ogni messaggio aspetta un ack e si riprova. |
| **C. Replica di gilda** (solo se serve) | Bacheca pubblica: "chi me lo fa?", stato visibile a tutti. | È il vecchio §6: un secondo sync, circa 1250 righe, su un server che scarta i sussurri a raffica. |

### 3.6 Stati

Il nome interno è già la frase che si legge in UI.

**Committente** (`side = "out"`):

```
bozza ─► richiesta inviata ─► materiali in viaggio (n/N) ─► consegnato ─► chiuso
   │            │                       │
   └────────────┴───────────────────────┴─► annullato / restituito
```

**Artigiano** (`side = "in"`):

```
richiesta ricevuta ─► materiali arrivati (n/N) ─► in lavorazione (k/qty) ─► spedito ─► chiuso
        │                       │
        └───────────────────────┴─► rifiutato ─► restituito
```

- **Quando cambia lo stato:**
  - "consegnato" scatta quando nella cassetta del committente compare la busta
    `dlv` con il suo id;
  - "materiali arrivati" scatta quando nella cassetta dell'artigiano compare la
    `mat`.
- **Con lo scambio:** l'addon legge la finestra di scambio solo con chi ha un
  ordine con me: i materiali dati (punto 23), i pezzi e gli incantamenti dati
  (punto 24). Tutto il resto si segna a mano.
- **Chiesti con Ask (28/12, punto 22):** prima c'è la risposta. Chi chiede:
  `asked` ─► `accepted` ─► `sent` (Given) o `queued` (Send alla cassetta), o
  `declined`. Chi crafta: `asked` ─► `received` e poi come gli altri, o
  `declined`; `withdrawn` se chi ha chiesto ritira.
- **Chiusura da sola (27/12):** "consegnato", "spedito" e "restituito" non si
  fermano. Dicono com'è finito (`closedFrom`) e l'ordine passa subito a
  "chiuso", e quindi alla History. Prima ci voleva Close a mano, sui due lati.

### 3.7 Spedizione automatica

**Come funziona.** Le buste da spedire stanno in una coda (`outbox`). Il
committente vi mette la richiesta e i materiali, l'artigiano la consegna o la
restituzione.

La coda contiene **lavori**, non buste: "i materiali dell'ordine k3f9 a Tizio".
Quante buste servono si decide alla cassetta, dalle pile che ci sono davvero in
borsa: 60 Dreamfoil in tre pile da 20 sono tre allegati, in 20 + 20 + 15 + 5
sono quattro. È quello che fa TSM su Forever (`Mail/Internal/Send.lua`), con la
stessa precedenza: prima la pila con la quantità esatta, poi le pile intere, e
una divisione sola alla fine, in uno spazio libero. Quando un lavoro parte, le
sue buste si scrivono nell'ordine, così se la cassetta si chiude a metà si
riprende dalla prossima con lo stesso n di N. Con la cassetta aperta, un clic su "Spedisci" la svuota in ordine,
una busta alla volta:

1. controlla che gli oggetti della busta siano nelle borse e non bloccati;
2. divide le pile quando serve, aspettando l'aggiornamento delle borse;
3. allega (`C_Container.PickupContainerItem` + `ClickSendMailItemButton`);
4. chiama `SendMail(destinatario, oggetto, testo)`;
5. aspetta `MAIL_SUCCESS` o `MAIL_FAILED`. Con il successo segna la busta come
   spedita e passa alla prossima.

Un'opzione, spenta in partenza, permette di spedire appena si apre la cassetta,
senza clic.

**Paletti,** perché la posta non si richiama indietro:

- **quando:** solo con la cassetta aperta. Se si chiude, la coda si ferma e
  riprende dalla busta dopo l'ultima andata a buon fine;
- **a chi:** solo a personaggi della gilda presenti nel registro, o agli alt
  dello stesso account. Un nome scritto a mano non diventa mai destinatario
  automatico;
- **cosa:** solo gli oggetti del piano di quella busta, mai "tutto quello che
  c'è". Gli oggetti vincolati sono esclusi;
- **errori:** al primo `MAIL_FAILED` la coda si ferma e dice perché;
- **lavoro in corso del giocatore:** se nella scheda di invio ci sono già
  allegati messi a mano, la coda non parte;
- **costo:** prima del clic il riepilogo mostra quante buste partono, a chi e
  quanto costano (`GetSendMailPrice`);
- **traccia:** quello che è partito resta nella storia dell'ordine.

## 4. UI

### 4.1 Punti d'ingresso

- **Dettaglio ricetta nel registro:** "Aggiungi alla lista [qtà]" e "Chiedi a
  [artigiano ▼]". Il menu mette per primi gli artigiani online.
- **Elenco artigiani di una ricetta:** clic destro su un nome, "Chiedi a Tizio".
- **Tooltip di un oggetto in lista:** "Lista: 28 di 60".
- **Comandi:** `/rr lista` e `/rr ordini`.
- **Import:** dalle ricette tracciate di Blizzard (`GetRecipesTracked`) e dalla
  coda di craft di TSM (`CraftingQueueIterator`), per chi usa già l'uno o l'altra.
- **Bottone nella finestra professioni di Blizzard:** scartato. TSM la sostituisce
  con la sua, quindi spesso il bottone non si vedrebbe, e sarebbe un aggancio in
  più da mantenere.

### 4.2 Lista della spesa e scheda "Ordini"

**Cambiato scrivendo la fase 1:** la lista della spesa non è una sottoscheda
della finestra principale, ma una finestra sua (`UI/ShoppingListFrame.lua`), e
fa anche da finestrella all'asta (§4.3). I motivi:
- la finestra principale (1200x750) all'asta copre quello che si compra;
- le sue viste sono intrecciate in un file di 6600 righe, e una quarta vista lo
  toccava in molti punti.

La si apre dal bottone "Craft list" nella barra del titolo (fino al 23/12
anche dal clic destro su "+ List", che allora stava nell'intestazione del
dettaglio), con `/rr list` e dalle opzioni. La scheda "Ordini" della finestra
principale resta per Inviati e Ricevuti, dalla fase 2.

Il bozzetto qui sotto è il disegno originale. Nella finestra vera le ricette
stanno sopra, con il numero di craft (- e +) e la x per toglierle, e i
materiali sotto, con le stesse colonne.

```
┌ Ordini ─ [Lista della spesa] [Inviati 2] [Ricevuti 1] ─────────────────────┐
│ Ricette                                       qtà    per                    │
│   Flask of Supreme Power                    [  2]   Tizio ▼            [x] │
│   Major Healing Potion                      [ 20]   io                 [x] │
│                                                                            │
│ Materiali                 servono   hai   alt  mancano   prezzo            │
│   Dreamfoil                   60     12    20      28    28 × 1g 20s       │
│   Mountain Silversage         20      0     0      20    20 × 2g 05s       │
│   Black Lotus                  2      0     0       2     2 × 45g          │
│   Crystal Vial                22     10     —      12    venditore 20c     │
│   ▸ Runecloth Bolt             4      0     —       4    [compra | crafta] │
│                                                                            │
│ Materiali ~172g · il flask già fatto all'asta: 2 × 95g                     │
│ [Cerca all'asta]  [Lista Auctionator]  [Copia per TSM]  [Ordina a Tizio]   │
└────────────────────────────────────────────────────────────────────────────┘
```

- **"hai":** borse e banca del personaggio. **"alt":** viene da Syndicator o da
  TSM; senza nessuno dei due la colonna non c'è.
- **"mancano":** scende da solo con `BAG_UPDATE` mentre si compra.
- **"▸":** apre un reagente craftabile. Con "crafta", i suoi reagenti entrano
  nella lista e si vede chi lo fa in gilda.
- **"Ordina a Tizio":** crea l'ordine e mette in coda le buste (§3.7).

### 4.3 Finestrella all'asta

Si apre con l'asta (c'è un'opzione) e mostra solo i mancanti:

```
┌ Da comprare ─────────────── ✕ ┐
│ Dreamfoil              28     │
│ Mountain Silversage    20     │
│ Black Lotus             2     │
│ ───────────────────────────── │
│ [Cerca tutto] [Copia per TSM] │
└───────────────────────────────┘
```

Cosa fanno i bottoni dipende da quale asta è a schermo:

| a schermo | "Cerca tutto" / clic su una riga | "Copia per TSM" |
|---|---|---|
| asta di Blizzard con Auctionator | `MultiSearchAdvanced` con i mancanti e le quantità | c'è, se TSM è installato |
| asta di TSM (`TSM_API.IsUIVisible("AUCTION")`) | non c'è: i risultati di Auctionator finirebbero fuori schermo | in evidenza |
| asta di Blizzard senza Auctionator | `SetSearchText` + `StartSearch`, una riga alla volta | c'è, se TSM è installato |

- **"Copia per TSM":** apre un campo con la stringa già selezionata, per
  esempio `i:13464/x28;i:13465/x20;i:13468/x2`. Si copia con Ctrl+C e si incolla
  nella ricerca Shopping di TSM. Un addon non può scrivere negli appunti, quindi
  meglio di così non si può fare.
- **"Lista Auctionator"** (nella scheda): `CreateShoppingList` con il nome "Recipe
  Registry". La lista resta in Auctionator.
- **Oggetti vincolati:** non si cercano e non si spediscono. In lista portano
  l'etichetta "solo scambio o lo mette l'artigiano".

### 4.4 Alla cassetta

**Cambiato il 23/12 in prova:** la finestrella separata non c'e' piu'. Aperta
insieme a "Craft orders" se ne stava sopra o sotto a pezzi, e diceva in piccolo
cose che la finestra grande dice gia'. Ora alla cassetta si apre "Craft orders"
stessa, se c'e' qualcosa da spedire o e' arrivata una busta d'ordine (su
Received); in fondo ha la riga della coda, con il dettaglio delle buste nel
tooltip, e il bottone Send, che durante l'invio diventa Stop. Se era stata la
cassetta ad aprirla, si richiude con lei; aperta a mano, resta. Le finestre
libere, poi, salgono tutte intere sopra le altre quando si aprono o si
cliccano. Dal 26/12 la regola è una sola, `Style.SetupWindow`, per la finestra
principale e per "Craft list": strato MEDIUM, dentro lo schermo, in primo piano
al clic, chiusa da Esc (punto 11).

Il disegno originale, per memoria. Si apriva con la cassetta, sia con quella di
Blizzard sia con quella di TSM:

```
┌ Recipe Registry ─────────────────────────────┐
│ Da spedire                                   │
│   Tizio · 2x Flask of Supreme Power          │
│     richiesta + 2 buste di materiali         │
│   Caio · consegna 4x Major Healing Potion    │
│ 4 buste · 1s 20c                             │
│ [Spedisci]                                   │
│ ──────────────────────────────────────────── │
│ Arrivate: 1 busta d'ordine da Caio           │
└──────────────────────────────────────────────┘
```

Durante l'invio la riga mostra "3 di 4" e, se la coda si ferma, il motivo.

### 4.5 Ricevuti (lato artigiano)

```
┌ Ricevuti ──────────────────────────────────────────────────────────────────┐
│ Caio · 2x Flask of Supreme Power                                           │
│   materiali 2/2 arrivati · craftati 1/2                                    │
│   [Apri ricetta]  [Consegna]  [Rifiuta e rimanda]                          │
└────────────────────────────────────────────────────────────────────────────┘
```

- **"Craft"** (era "Apri ricetta"): lancia il prossimo craft dell'ordine, come
  "Craft next" (§0, fase 3). Il mestiere aperto dal bottone si richiude da
  solo a serie finita (26/12), ma solo se:
  - la serie non è stata interrotta;
  - in quel mestiere non resta altro di pronto;
  - è passato un secondo dall'ultimo pezzo, perché le borse si aggiornino.

  Una finestra aperta a mano resta aperta. "Aperto dal bottone" si segna in
  `PreClick` del gemello, prima che lo spell parta: segnato in `PostClick`,
  arrivava dopo `TRADE_SKILL_SHOW` e la finestra restava aperta (prova del
  27/12). Si chiude anche quando l'ultimo pezzo lo fa la finestra di Blizzard.
  `/dump RecipeRegistry.Crafting.closeNote` dice perché l'ultima volta è
  rimasta aperta.
- **Conteggio:** sale con `UNIT_SPELLCAST_SUCCEEDED` dello spell della ricetta
  (l'evento del pezzo fatto non dice la ricetta).
- **"Mail result"** (era "Deliver"): mette in coda una busta con la quantità
  ordinata, cioè le copie per la resa della ricetta, e nient'altro. Senza procs
  non c'è niente da decidere: se in borsa c'è di più, il resto è
  dell'artigiano e resta lì. Se ce n'è meno, il bottone dice quanti ne
  mancano. Compare a craft finiti, o se il risultato è già tutto in borsa.
- **"Mark as traded"** (era "Handed over"): l'ho dato con uno scambio,
  l'ordine si chiude. Stesse condizioni.
- **"Refuse":** mette in coda una busta `ret` con quello che era arrivato. Non
  c'è più dopo il primo craft, perché i materiali sono diventati i pezzi fatti.
  Resta spento finché quello che è arrivato non è nelle borse, cioè preso
  dalla cassetta: la busta parte dalle borse.
- **Ordine dei bottoni (27/12):** Craft a destra, poi il passo dopo, Refuse
  per ultimo a sinistra. Finiti i craft, al posto di Craft compare il passo
  dopo. Per non prendere il secondo clic di Craft, i bottoni di una riga che
  cambiano mentre è a schermo restano spenti per 0,8 s. Prima, a craft finito,
  Refuse scivolava sotto il mouse dove c'era Craft.

### 4.6 Inviati (lato committente)

Una riga per ordine, con lo stato scritto come frase e la data dell'ultimo
passaggio, per esempio "materiali in viaggio (2/2), spediti ieri". Le azioni
cambiano con lo stato: annulla, rimetti in coda una busta fallita, segna come
ricevuto (per lo scambio).

## 5. Funzioni proposte

| # | funzione | priorità |
|---|---|---|
| F1 | lista della spesa da qualunque ricetta del registro, con quantità | MVP |
| F2 | reagenti × quantità, aggregati su tutta la lista | MVP |
| F3 | quanto se ne ha: personaggio sempre, alt con Syndicator o TSM | MVP |
| F4 | ricerca all'asta: Auctionator con le quantità, stringa per TSM, fallback di Blizzard | MVP |
| F5 | costo stimato e confronto con l'oggetto già fatto (`Market`) | MVP |
| F6 | ordine a un artigiano: buste di richiesta e materiali, divise a 12 allegati | fase 2 |
| F7 | spedizione automatica della coda, con i paletti del §3.7 | fase 2 |
| F8 | riconoscimento delle buste d'ordine in cassetta, sui due lati | fase 2 |
| F9 | rifiuto e restituzione | fase 2 |
| F10 | conteggio dei craft e consegna della quantità ordinata | fase 3 |
| F11 | scambio come modo di consegna (incantamenti); dal 28/12 si chiedono con Ask (punto 22) | fase 3 |
| F12 | consegna a un alt (`recipient`) | fase 3 |
| F13 | reagenti craftabili da aprire: compro o crafto, e chi li fa in gilda | fase 4 |
| F14 | avvisi diretti fra giocatori online | **tolta** il 27/12: il sistema è asincrono, e un sussurro sul progresso del craft serve a poco (l'utente). Vale per la posta: con Ask i due sono online, e la risposta serve (punto 22) |
| F15 | modelli ricorrenti ("pozioni del raid"): le liste salvate della Craft list (§9, punto 18) | fase 4 |
| F16 | "Lista: 28 di 60" nel tooltip | MVP, costa poco |
| F17 | import dal tracker di Blizzard e dalla coda di craft di TSM | MVP, costa poco |
| F18 | materiali a carico dell'artigiano, riga per riga | fase 2 |

Restano fuori: pagamenti e contrassegno, lettura della finestra di scambio
(dal 28/12 tranne che con chi ha un ordine con me, punti 23 e 24),
bacheca pubblica di gilda (livello C).

Due cose che costano poco:

- **"Costa meno comprarlo fatto":** quando l'oggetto pronto all'asta costa meno
  dei materiali, la lista lo dice.
- **Ritardo della posta:** se su Forever le buste con oggetti fra account diversi
  ci mettono un'ora come in vanilla, "materiali in viaggio" deve dirlo. Va
  verificato (§8).

## 6. Cosa recuperare dal vecchio ramo

Il vecchio addon ha circa 8000 righe di Lua per l'API di TBC, più 32 spec. Se ne
riprende meno di un quinto del codice, ma quasi tutte le decisioni.

| parte | righe | verdetto |
|---|---|---|
| `Store/StateMachine` | 130 | riprendere, con meno stati (§3.6) |
| `Mail/MailMarker` | 253 | adattare al formato compatto per i 500 caratteri |
| `Store/CraftOrdersStore` | 610 | adattare: schema nuovo, niente event log |
| `Planner` + `Shopping` | 393 | riscrivere sul database di Forever, su `MultiSearchAdvanced` e sulla stringa TSM |
| `Mail/BagScan` | 126 | sostituire con `C_Container` più Syndicator o TSM |
| `Mail/Mailbox`, `MailScanner` | 542 | adattare: la logica di lettura regge, le chiamate vanno portate |
| `Mail/MailAssistant` | 604 | riscrivere come coda automatica (§3.7); la divisione in buste si riprende |
| `Sync/*` | ~1250 | lasciare: serve solo per il livello C |
| `UI/*` (Board, CartPanel, OrderDialog, ShoppingWindow) | ~2850 | riscrivere sulla scheda di RR; come riferimento dei flussi |
| `ExternalTabs.lua` e API pubblica RR → Orders | ~290 + doc | non servono più |
| spec | 32 | riprendere quelle pure (marcatore, stati, planner) dopo l'adattamento |

**Decisioni del vecchio roadmap che restano valide:**
- niente lettura dello scambio;
- etichette scritte come frasi;
- divisione Inviati/Ricevuti;
- lo scambio come modo pari alla posta;
- la consegna a un alt;
- i modelli;
- prima il percorso felice della posta.

**Decisioni superate il 20/12:**
- **"Niente invio automatico":** ora è automatico, con i paletti del §3.7.
- **Il dialogo sui procs (§9.8b-c):** su Forever i procs non ci sono.

## 7. Piano a fasi

Ogni fase si rilascia da sola, a tre giorni dalla precedente.

1. **Lista della spesa.** F1-F5, F16, F17. È tutta locale e si prova da soli.
   Spec: planner, aggregazione, inventario finto, ponti verso Auctionator e TSM
   finti, con e senza ciascuno.
2. **Ordini per posta.** F6-F9 e F18. Per provarla bastano due personaggi, anche
   sullo stesso account.
3. **Lavorazione e consegna.** F10-F12.
4. **Rifiniture.** F13-F15.
- **C. Bacheca di gilda,** solo se la chiedete.

## 8. Da verificare in gioco

- **L'esito di una busta.** La coda considera spedita una busta con oggetti solo
  se, dopo `MAIL_SEND_SUCCESS` o `MAIL_SUCCESS`, gli allegati sono spariti dalla
  scheda di invio: un esito arrivato con gli allegati ancora lì è della busta
  prima. Si regge sul fatto che il client svuota gli allegati quando la busta
  parte (`SendMailFrame_Reset` di Blizzard pulisce solo i campi di testo). Da
  vedere in gioco: se gli allegati sparissero un attimo dopo l'evento, la coda
  aspetta fino a un secondo e regge lo stesso.
- **Il nome del destinatario e del mittente.** Le chiavi dei membri sono "Nome
  Cognome", e TSM su Forever spedisce a quella forma. Il mittente che
  `GetInboxHeaderInfo` riporta potrebbe invece essere il solo nome: la lettura
  della cassetta accetta le due forme (il solo nome diventa il membro con quel
  nome, se ce n'è uno solo), ma va visto in gioco quale arriva.
- **Open All e gli agganci:** che `TakeInboxItem` agganciato legga ancora gli
  allegati (l'aggancio gira subito dopo la chiamata, prima della risposta del
  server, ma va visto); che le buste d'ordine, che hanno un testo, restino in
  cassetta dopo Open All; se l'apertura in blocco di TSM passa da quelle
  funzioni. Se non ci passa, vale l'elenco della busta.
- **Leggere il testo di una busta:** `GetInboxText` la segna come letta, e il
  testo potrebbe non essere pronto al primo `MAIL_INBOX_UPDATE`. La lettura
  aspetta mezzo secondo dopo l'ultimo aggiornamento; se in gioco una busta
  d'ordine non venisse riconosciuta al primo colpo, la si rivede alla prossima
  apertura.
- **Allegati e invio da codice:** TSM li fa su Forever da un thread, quindi dovrebbe
  funzionare anche il nostro. Va comunque provato con una busta vera, prima su
  un alt dello stesso account.
- **Ritardo della posta con oggetti,** fra personaggi dello stesso account e di
  account diversi.
- **Pile divise:** quanto ci mette la borsa ad aggiornarsi dopo
  `SplitContainerItem` e prima dell'allegato. TSM aspetta il segnale di
  aggiornamento, e faremo lo stesso.
- **Insieme a TSM** (letto nel codice di TSM 4.15.14, 21/12): TSM apre la
  posta sempre sulla sua scheda Inbox, e lì la nostra coda lavora. La sua scheda
  **Send** invece, finché è a schermo, si prende ogni allegato messo nel modulo
  d'invio (`MAIL_SEND_INFO_UPDATE`), lo mette nella sua lista e svuota il
  modulo: la coda si ferma con "tsm-send-tab", che dice di tornare alla scheda
  Inbox e di togliere i nostri materiali dalla lista di TSM. Niente parte di
  sbagliato, perché gli allegati si controllano prima di spedire. Quale scheda
  sia aperta TSM non lo dice, quindi ci si accorge solo quando l'allegato
  sparisce. TSM sostituisce `TakeInboxItem`, `TakeInboxMoney`,
  `AutoLootMailItem` e `SendMail` con funzioni sue, ma le chiama per nome:
  i nostri agganci scattano comunque. La sua apertura in blocco legge il testo
  (segna lette le buste) e cancella solo le buste senza testo e vuote, quindi
  non le nostre. Da provare in gioco.
- **Conferma "sconosciuto".** Spedendo oggetti a chi il gioco considera uno
  sconosciuto, il server non spedisce ma chiede conferma in una finestra
  protetta (`SECURE_TRANSFER_CONFIRM_SEND_MAIL`, Blizzard_SecureTransferUI) che
  un addon non può né toccare né leggere; il bottone si abilita dopo qualche
  secondo. La coda la segnala in fondo a "Craft orders" e aspetta fino a 60 s; se la
  conferma non arriva si ferma con "confirm-declined", che dice di controllare
  prima di rispedire (se il giocatore conferma dopo, la busta parte lo stesso).
  Da vedere in gioco se un compagno di gilda la fa scattare: di norma no.
- **Craft next** (fase 3):
  - che `CraftRecipe(spell, n)` con n > 1 faccia davvero n craft. TSM, se la
    ricetta non è stata "preparata" in un frame precedente, ne fa uno solo, "per
    un bug di Blizzard"; noi chiamiamo dal clic, senza preparazione. Se in
    gioco ne parte uno solo, è quel bug, e il rimedio va cercato lì;
  - che `UNIT_SPELLCAST_SUCCEEDED` porti lo spell della ricetta, e che lo spell
    del registro sia quello che `GetRecipeInfo` dice imparato;
  - che il nome di `GetBaseProfessionInfo` si riconosca come mestiere (anche in
    altre lingue) e che il bottone protetto apra il mestiere giusto, Smelting
    per Mining;
  - che il gemello protetto stia sopra al bottone, segua la finestra spostata e
    sparisca in combattimento senza errori "azione bloccata";
  - un incantamento scelto con `OpenRecipe` e lanciato dalla finestra si conta.
- **Consegna a un alt:** la busta parte verso un alt fuori gilda (scatta la
  conferma "sconosciuto"?), e l'alt sullo stesso account la riconosce.
- **Quantità in Auctionator:** come usa `quantity` su Forever, se la mostra
  soltanto o se la usa per l'acquisto.
- **Nomi per la ricerca:** Auctionator cerca per nome, quindi i nomi vanno
  caricati prima (`Item:ContinueOnItemLoad`). La stringa per TSM usa gli id e
  non ha questo problema.

- **Ask** (punti 22 e 24, provato solo con gli spec):
  - oggetti e incantamenti nella stessa richiesta, e una di soli oggetti con il
    risultato spedito: chi ha chiesto legge "on its way by mail";
  - due account, o un compagno con la stessa build: la richiesta arriva, la
    finestrella si apre con il suono, la risposta torna;
  - in combattimento la finestrella aspetta la fine;
  - verso chi non ha l'addon la riga dice "Asked in chat only" dopo 30 secondi;
  - un reload in mezzo, da una parte e dall'altra;
  - i materiali spediti dopo un Accept finiscono nello stesso ordine.
- **Lo scambio che si riempie** (punto 23, provato con gli spec e un gioco finto):
  - il nome dell'altro da `UnitNameUnmodified("NPC")`: nome e cognome;
  - una pila da dividere: entra la parte giusta;
  - finito lo scambio, le righe escono dalla lista da sole; annullato, no;
  - un ordine da più di sei pile, in due scambi;
  - lato artigiano: i pezzi craftati entrano, quelli già in borsa per conto suo
    no (c'è il bottone);
  - un incantamento dato in uno scambio si conta quando lo scambio va, e
    l'ultimo chiude l'ordine da solo; annullato lo scambio, no;
  - se non si chiude: nel registro di debug, scope `orders`, le righe
    `trade-cast`, `trade-accept` e `trade-settled` dicono quale segnale manca.
- **Le scorciatoie** (punto 26, provate solo con gli spec):
  - il clic su `[Open orders]` in chat apre For others;
  - la zona dell'altro nel tooltip è quella giusta, anche dopo che si è spostato;
  - il clic su una riga apre il sussurro a lui, nome e cognome;
  - Opzioni, Keybindings, Recipe Registry: ci sono i due tasti, e vanno.
- **Riempire lo scambio da codice: funziona** (28/12, l'utente). Il comando
  della prova, con una Major Healing Potion (13446) in borsa:
  `/run C_Timer.After(1,function() for b=0,4 do for s=1,C_Container.GetContainerNumSlots(b) do if C_Container.GetContainerItemID(b,s)==13446 then C_Container.PickupContainerItem(b,s) ClickTradeButton(1) return end end end print("no potion") end)`

Il tutorial, dal 29/12:

- Il fumetto sta dove deve, con la freccia sul bottone, anche con la finestra
  contro il bordo dello schermo e con la scala cambiata.
- Dal "?", tutti e due i giri fino in fondo.
- I fumetti degli ordini escono da soli: su Order, su Request, su Send alla
  cassetta, su Craft dopo il primo Accept.
- Il giro di base parte da solo con i dati salvati dell'addon messi da parte.

## 9. Domande aperte

1. Un addon solo, con gli ordini come modulo spegnibile di RecipeRegistry_Forever?
   **Sì** (19/12).
2. Prima versione senza replica di gilda, con la posta come trasporto?
   **Sì**: è il piano della fase 2, accettato partendo con il ramo.
3. Prima la richiesta e poi i materiali, quando l'artigiano risponde, o tutto
   insieme? **Tutto insieme** (21/12). Non c'è una risposta "accetto"
   dell'artigiano nella posta: chi vuole chiedere prima lo fa in chat. La
   casella "solo richiesta, materiali dopo", decisa insieme a questa risposta, è
   stata tolta lo stesso giorno: vedi in testa, "Tolto il 21/12".
4. Spedizione con un clic su "Spedisci", o anche l'opzione di spedire appena si
   apre la cassetta? **Il clic**, con l'opzione, spenta in partenza, di partire
   all'apertura (21/12).
5. Per gli alt: se ci sono sia Syndicator sia TSM, quale preferire?
   **Syndicator**, com'è scritto nella fase 1.
6. Scegliere l'artigiano quando sono tanti. **Fatto il 26/12.** Esempio
   dell'utente: una Mana Potion la sanno fare 40 persone, e io la voglio
   dall'amico con cui mi sono accordato o che me la fa di solito, senza
   cercarne il nome a mano. Il menu dell'artigiano ne mostrava al massimo 12,
   e gli altri non si potevano scegliere. Ora il bottone apre un selettore:
   - in cima, una ricerca per nome che prende il fuoco appena si apre;
   - sotto, tutti gli artigiani in una lista che scorre: io, poi chi è
     online, poi gli altri in ordine alfabetico;
   - Invio sceglie il primo della lista;
   - in fondo, fissi, "Nobody yet" e, per una riga di un compagno,
     "Deliver to..." (era "Details...", fino al 26/12).
7. I materiali che spettano all'artigiano. **Separati, nella scheda For
   others. Fatto il 26/12.** Prima l'artigiano lo scopriva solo da Deliver
   ("Not in your bags yet"), a craft finiti. Ora For others ha, sotto gli
   ordini, la tabella "Materials you provide":
   - ci sono i `crafterSupplies` degli ordini ricevuti ancora da craftare,
     vincolati compresi, per i craft che mancano
     (`ShoppingList:GetCrafterMaterials`);
   - quello che manda il committente non c'è: arriva per posta, e lo stato
     dell'ordine dice quante buste sono arrivate;
   - le colonne sono quelle di My list: Need, Bags, Bank, To get, Cost
     ("bound", "vendor" e il prezzo). La riga è verde quando in borsa ce n'è
     abbastanza; il tooltip dice per quali ordini e per chi;
   - il conto è separato da My list anche nei numeri: le righe della lista
     non entrano, e la borsa la contano per intero tutte e due le schede.

   L'utente si aspetta che siano soprattutto vincolati o da venditore, più
   che da asta. Il clic sulla riga cerca all'asta come in My list; una
   ricerca di tutti insieme non c'è, per ora.
8. "Chi mette i materiali" si trovava male. **Fatto il 26/12.** L'utente non
   l'aveva più trovato: stava solo in "Details...", in fondo al menu
   dell'artigiano, e solo quando l'artigiano della riga era un compagno. Ora
   è nella tabella dei materiali per ricetta, nella colonna By, sotto ogni
   ricetta di un compagno:
   - "me" vuol dire che lo spedisco io e conta nei miei materiali;
   - "crafter" vuol dire che lo mette lui: la riga va in fondo al gruppo, in
     grigio, e non conta né per la spesa né per la busta;
   - un clic passa dall'uno all'altro;
   - un vincolato dice "crafter" e non si cambia.

   Details restava per la consegna e per chi riceve il risultato; tolto il
   26/12 (punto 11).
9. I reagenti craftabili (F13). **Proposta del 26/12, da confermare.**
   Esempio dell'utente: una ricetta vuole X Bolt of Runecloth, e il sarto a
   cui la chiedo sa fare anche i bolt. Forse conviene mandargli la Runecloth
   e fargli fare anche quelli. Proposta:
   - **Stesso artigiano: risoluzione automatica proposta.** Se l'artigiano
     della riga sa fare il reagente, in qualunque suo mestiere, la tabella
     per ricetta lo dice e confronta i prezzi: il reagente fatto contro i
     suoi materiali. Un clic sceglie di mandare i materiali di base. L'ordine
     prende la ricetta del reagente come riga in più, e il Craft dell'artigiano
     fa prima quella. Si scende anche di più livelli, finché resta lo stesso
     artigiano.
   - **Un altro artigiano: niente catena automatica.** L'oggetto fatto da B
     deve arrivare ad A prima del suo craft, e la posta non lega le due buste.
     La tabella dice chi in gilda lo sa fare, e un clic lo aggiunge alla lista
     come riga a parte, con il suo artigiano. Il risultato arriva a me e
     parte con l'ordine principale, contato dai materiali come oggi.

   **Approvata dall'utente il 26/12**, con due punti fermi:
   - è **facoltativa**: la scelta è del committente, reagente per reagente.
     Senza un suo clic l'ordine resta com'è;
   - resta da decidere come si porta il reagente: **ordine a parte** o
     **sotto-ordine** dell'ordine principale, all'invio e alla ricezione.

   **Deciso il 26/12:**
   - **solo lo stesso artigiano.** L'altro artigiano è escluso del tutto,
     anche la scorciatoia della riga a parte: chi vuole il reagente da un
     altro lo ordina a mano, come ogni altra ricetta;
   - **una riga in più nello stesso ordine**: una busta sola, e il Craft
     dell'artigiano fa prima il reagente;
   - **il conto si converte**: il reagente sparisce dai materiali e al suo
     posto entrano quelli della sua ricetta. Esempio: 8 Bolt of Runecloth per
     craft, N craft chiesti: servono 8N bolt; con la ricetta del bolt (4
     Runecloth per 1 bolt) sono ceil(8N / resa) craft del bolt, cioè M
     Runecloth da mandare. Gli 8N bolt non contano più né nella spesa né
     nella busta, e l'ordine porta la riga del bolt con quei craft;
   - la conversione vale per tutta la quantità. Chi ha già dei bolt in borsa
     non la accende e li manda come oggi.

   **Fatto il 26/12, da provare in gioco:**
   - nella colonna By, un reagente che l'artigiano della riga sa fare ha la
     freccetta e apre un menu con tre scelte: "I send it", "<artigiano>
     provides it", "<artigiano> crafts it from <materiali>". La terza dice
     quanto si risparmia, o quanto costa in più, fra il reagente pronto e i
     suoi materiali;
   - un livello solo: i materiali di base di un reagente convertito hanno
     le due scelte di sempre;
   - il reagente convertito resta nel gruppo in grigio, come quelli che
     mette l'artigiano, con "crafted xN"; i materiali di base stanno fra
     quelli da mandare, per la quantità intera (`reagent.total` nel planner);
   - la scelta si salva sulla riga (`entry.convert`) e si perde se cambia
     l'artigiano;
   - l'ordine porta la riga del reagente segnata `part`, prima delle altre.
     Nel marcatore è il campo `p=`, con le posizioni delle righe;
   - l'artigiano la crafta per prima e non la consegna
     (`Crafting:DeliveryItems`);
   - un ordine annullato torna in lista con la scelta, non con una riga in
     più.

10. CHANGELOG, README e screenshot della pagina dell'addon. **Alla fine**,
    quando si è pronti a rilasciare (26/12): vanno riscritti tutti e tre,
    perché descrivano il comportamento finale.
11. Rifinitura dell'interfaccia, chiesta dall'utente il 26/12. **Fatta, da
    provare in gioco:**
    - **colori dei materiali in My list.** Giallo quando quello che manca è
      tutto in banca o sugli alt: si va a prendere, non si compra, e la riga
      non ha prezzo. Arancione quando c'è solo in parte. Verde come prima,
      quando in borsa basta. Il costo, la spesa e le ricerche contano solo
      quello da comprare (`Planner.ToBuy`), e il tooltip dice quanto prendere
      dalla banca, quanto dagli alt e quanto comprare;
    - **Details tolto.** La consegna sta nell'intestazione della ricetta di un
      compagno ("made by Tizio, to Caio Alt" o "in person"), e un clic lì apre
      il menu: io, i miei alt, di persona con uno scambio. Lo stesso menu si
      apre da "Deliver to..." nel selettore dell'artigiano;
    - **"You" dappertutto**, non più a volte "Me";
    - **una regola sola per le finestre** (`Style.SetupWindow`, §4.4);
    - **niente Craft in fondo** a My list e a For others: ogni riga ha il suo,
      e due bottoni con la stessa scritta confondevano;
    - **la busta per le persone** (§3.4): etichetta fra lettera e dati, i
      dati nascosti a chi ha l'addon, l'id come `#K7Q2MD`;
    - **la scheda History**, terza della finestra: gli ultimi 50 ordini chiusi
      o annullati, miei e per gli altri, in sola lettura. Ogni riga dice chi,
      cosa, com'è finita ("Delivered", "Returned by the crafter", "Handed over
      in a trade"...), cosa è partito e cosa è arrivato; il tooltip ha la
      storia dell'ordine. Prende il posto della casella "Show closed" di For
      others. L'archivio ne tiene 50 (`OrderStore.MAX_CLOSED`): chiuderne uno
      toglie il più vecchio, mai uno aperto o con una busta ancora in coda.
      Un ordine ricevuto che se ne va lascia la sua chiave in `db.gone` per
      31 giorni, più di quanto vive una busta: la busta svuotata resta in
      cassetta, e senza quella chiave tornerebbe un ordine nuovo con "tutti i
      materiali arrivati" (visto il 27/12, dopo che CurseForge aveva cancellato
      la memoria degli ordini). Per dire com'è finita l'ordine si segna da dove si è chiuso
      (`closedFrom`), cosa ha spedito l'artigiano (`shipped`) e se l'ha dato
      a mano (`handedOver`); gli ordini chiusi prima dicono solo "Closed".
12. Seconda prova in gioco, 27/12, con due personaggi dello stesso account.
    Riprovate e a posto la mattina dopo, anche con l'interfaccia di TSM: la
    finestra del mestiere si chiude con uno e con due mestieri (il registro
    "orders" lo conferma: `close closed` dopo First Aid e dopo Alchemy).
    **Fatte:**
    - **chiusura da sola** degli ordini consegnati, spediti e restituiti, sui
      due lati (§3.6);
    - **bottoni dell'artigiano** con nomi che dicono cosa fanno, Refuse solo
      prima di craftare e coi materiali in borsa, ordine fisso e mezzo
      secondo di pausa quando cambiano (§4.5);
    - **la finestra del mestiere** segnata prima del clic e chiusa anche dopo
      i craft fatti dalla finestra di Blizzard (§4.5);
    - **materiali linkabili:** lo shift-clic passa da `HandleModifiedItemClick`
      come i bottoni di Blizzard, quindi va nella chat aperta, nella ricerca
      dell'asta o in quella di TSM; se nessuno lo prende apre la chat col link.
      Prima chiamava `ChatEdit_InsertLink`, che su Forever c'è solo con
      `loadDeprecationFallbacks` acceso. All'asta la chat non si apre da sola:
      Auctionator cerca con un `hooksecurefunc` su `ChatFrameUtil.InsertLink`,
      che resta `false`, e il ripiego apriva la chat sopra una ricerca già
      fatta;
    - **un materiale solo all'asta di TSM:** il clic lo cerca nella scheda
      Shopping di TSM, che si aggancia a `HandleModifiedItemClick` e fa
      partire la ricerca. Una lista intera resta "Copy for TSM";
    - **bug degli alt con Syndicator:** su Forever i nomi sono unici nella
      regione, e Syndicator salva "Nome Cognome" con il regolamento ("PvE") al
      posto del reame. Il confronto col solo nome non riconosceva il
      personaggio corrente, e la sua banca contava anche fra gli alt (6
      Mooncloth in banca, 2 "sugli alt" che erano da comprare). Corretto solo
      nel conto degli alt (`ShoppingList`, `playerIdentity`): le chiavi del
      registro e del sync non cambiano;
    - **promemoria degli ordini ricevuti** ("altrimenti l'artigiano non si
      accorge o non ricorda che ha roba da fare"): una riga in chat 8 s dopo
      il login o un /reload, non ai cambi di zona ("2 craft orders for
      guildmates: 1 to craft, 1 ready to deliver (from Tizio). Type /rr orders
      to see them."); un numero rosso sul bottone Craft list della finestra
      principale, con il dettaglio nel tooltip; le stesse righe nel tooltip
      della minimappa. Conta per tipo (`OrderStore:PendingKind`: da
      controllare, da craftare, da consegnare, in attesa di Send, in attesa
      dei materiali). Il salvataggio è dell'account: gli ordini di un altro
      mio personaggio non entrano nel numero, il promemoria li nomina a parte.
    - **le buste spedite in chat** ("spesso è talmente veloce che neanche ci
      si accorge di averli inviati"): a coda finita "Sent 3 mails: order
      #K7Q2MD to Tizio (2 mails), the result of order #ABC234 to Caio.";
      fermata a metà dice cosa è partito e perché si è fermata
      (`MailSend:Report`). I no di Send prima di partire restano nella
      finestrella;
    - **Refuse a craft iniziato:** chi ha craftato una parte e non può finire
      resta senza uscita (niente Refuse, niente Mail result). Rimandato, se ne
      riparla se serve (l'utente, 27/12).
13. Dopo la seconda prova, 27/12:
    - **requisiti della ricetta:** Truefaith Vestments vuole un Loom. Il piano
      la dava pronta (bastano i materiali, `GetCraftableCount`), Craft diceva
      "Crafting 1 ..." e `CraftRecipe` non faceva niente, senza errori. Ora
      `C_TradeSkillUI.GetRecipeRequirements` (quella con cui Blizzard spegne
      Create) entra nel piano: stato `REQUIRES`, bottone spento "Requires
      Loom", riga "Requires Loom". Avvicinarsi al Loom non manda eventi, e
      Blizzard rilegge i requisiti a ogni aggiornamento: col mestiere aperto si
      ricontrollano ogni secondo. I nomi visti restano nel salvataggio degli
      ordini (`requirements`), così a mestiere chiuso la riga dice "Ready:
      requires Loom". Il nostro database non ha i requisiti. Prima prova: la
      riga diceva "Ready to craft" accanto a "Requires..." (il bottone da 64 px
      taglia il testo): ora lo stato della riga viene dal piano del suo Craft,
      la lista si ridisegna quando cambiano i requisiti, e il bottone scrive
      "Requires Loom" solo se ci sta, altrimenti "Craft" spento con il motivo
      nel tooltip;
    - **un craft che non parte:** 1,5 s dopo il clic, senza inizio del lancio
      (`UNIT_SPELLCAST_START`) e senza lancio in corso, la sessione finisce e la
      finestra lo dice (`Crafting:CheckStarted`), con il requisito se c'è;
    - **il Send di una riga** (§ sopra, "l'ordine nasce al Send");
    - **gli alt spariti dal menu della consegna:** su Forever `GetRealmName` dà
      "" quando l'addon parte e "PvE" poco dopo; i personaggi erano salvati con
      il reame vuoto e il menu li cercava su "PvE". Un vuoto non cancella più
      il reame noto, il personaggio si risegna all'ingresso nel mondo, e vuoto
      vale "non si sa". Gli alt sono nostri (`OrderStore.characters`), non di
      Syndicator, che serve solo alla colonna Alts. Se l'unico altro
      personaggio è l'artigiano il menu lo dice ("No other character: X crafts
      it"), invece di "Your other characters show up here".
14. Sempre il 27/12, dopo la prova del Loom:
    - **la scomposizione per sé:** su una riga mia (chi la crafta sono io) un
      reagente che so fare e che manca in borsa si crafta prima, da solo e solo
      per la parte che manca (scelta dell'utente: "Da sola, solo il mancante").
      Es. Bolt of Runecloth per una veste: i bolt in borsa si usano, gli altri
      diventano una riga `part` con i loro materiali al posto dei bolt
      (`ShoppingList:SelfBreakdown`, `ResolveSelf`). Un livello solo. Le borse
      si contano in ordine di lista, così due righe non usano gli stessi bolt.
      Il Craft lancia prima i pezzi, poi la riga; la riga dice "Ready: <pezzo>
      first". Nella colonna By la cella del reagente dice "craft" o "buy": un
      clic lo scambia (`entry.buy[itemID]`), per chi preferisce comprarlo;
    - **gli attrezzi non fermano il bottone:** Enchant Chest - Stats chiede il
      Runed Truesilver Rod, e con un rod di grado superiore (che il gioco
      accetta) `GetRecipeRequirements` lo dava non soddisfatto: l'addon
      spegneva Craft. I requisiti di tipo Totem (rod, martelli: attrezzi in
      borsa) non contano più nel piano né nei nomi salvati; contano i posti
      (Loom, Anvil) e le zone. Se il lancio poi non parte, il messaggio nomina
      anche l'attrezzo che manca;
    - **la mano dell'incantamento:** il Craft di un incantamento sceglieva
      solo la ricetta nella finestra di Blizzard. Ora fa come il Create di
      Blizzard senza oggetto scelto: `CraftRecipe`, e il cursore diventa la
      mano per cliccare l'oggetto. Con la mano sullo schermo il controllo "non
      è partito" tace; se la mano non compare lo dice. Prima prova: la finestra
      si chiudeva e non partiva niente. Il registro mostra la chiusura subito
      dopo `C_TradeSkillUI.OpenRecipe`, già con la build vecchia che non
      lanciava: su Forever `OpenRecipe` col mestiere aperto lo chiude. Tolto:
      l'incantamento non si seleziona più nella finestra. La sessione di un
      incantamento non finisce alla chiusura del mestiere (se il gioco lo
      chiude mentre la mano aspetta) e conta quando va a segno, anche lanciato
      dalla finestra; il registro dice `targeting=` alla chiusura e al
      controllo dell'avvio.
15. Sempre il 27/12: con tante ricette la tabella dei materiali per ricetta
    diventa lunga. Un clic sull'intestazione di una ricetta chiude i suoi
    materiali (segno + / -), e chiusa l'intestazione dice lo stato della riga,
    lo stesso della tabella delle ricette. Resta chiusa nel salvataggio
    (`entry.collapsed`). Il menu della consegna di una ricetta di un compagno,
    che stava sul clic, passa al clic destro (resta anche in "Deliver to..."
    del selettore dell'artigiano).
16. Sempre il 27/12, il vicolo cieco dopo un craft parziale. Dopo il primo
    craft Refuse sparisce, perché i materiali sono diventati pezzi, e Mail
    result vuole la quantità intera: se l'artigiano non riusciva a finire,
    l'ordine restava aperto per sempre. Capita con un vincolato o con un
    materiale suo che non trova. Via d'uscita decisa dall'utente: **si consegna
    il fatto e tornano i materiali non usati.**
    - "Mail what's done" (due clic, come Refuse) compare quando c'è almeno un
      craft e non si può consegnare tutto. Il tooltip dice cosa parte;
    - i materiali che tornano si contano dalle ricette del registro: quello
      che è arrivato, più i pezzi delle righe "part", meno quanto hanno
      consumato i craft fatti (`Crafting:PartialDelivery`). Quelli
      dell'artigiano non tornano. Se in borsa ce n'è meno, parte quello che
      c'è e il tooltip dice il resto, così l'ordine non si blocca di nuovo;
    - è una consegna con il campo `s=` nel marcatore, i craft fatti per riga.
      Chi ha ordinato la vede chiudersi come "Delivered in part"; un addon
      senza il campo la legge come una consegna e basta;
    - con la consegna di persona c'è "Mark as traded", che basta dire.
17. Sempre il 27/12: "Materials you provide" in For others ha il suo Search
    all, come My list. Con l'asta di TSM, che una lista non la cerca, apre
    subito la stringa da incollare: in For others non c'è un "Copy for TSM".
18. Sempre il 27/12, le liste ricorrenti (F15). L'utente le vedeva come
    un'estensione dei preferiti; scelta invece la Craft list, perché è lì che
    una lista si compone e si usa, e lì ha già tutte le scelte (artigiano,
    consegna, chi mette cosa, craft o compro), che con i preferiti andrebbero
    rimesse a mano. I preferiti restano una stella, per personaggio; le liste
    salvate sono dell'account, come la Craft list, e non toccano `MainFrame`.
    - "Lists" in My list apre la finestrella "Saved lists": un nome e Save in
      cima, sotto una riga per lista con Add e Delete. Delete vuole due clic,
      come Clear. Un clic sul nome di una lista lo mette nella casella, e Save
      la aggiorna: sopra un nome salvato chiede un secondo clic ("Replace?").
      C'era anche Update, tolto lo stesso giorno: faceva quello che fa Save con
      lo stesso nome (l'utente). Il contenuto di una lista si apre sotto la sua
      riga, col + o col clic destro, come i materiali di una ricetta nella
      Craft list ("click destro e si esplode la lista", l'utente): una riga per
      ricetta, con quante e chi la fa. Prima stava solo nel tooltip, che ora
      dice cosa fanno i clic. Aperte, le liste possono non starci: l'elenco
      scorre;
    - i testi dicono "Craft list", il nome della finestra: "My list" è solo la
      sua scheda, e nella finestrella confondeva (l'utente);
    - si salvano le righe con le scelte, non quanto manca: quello si ricalcola
      ogni volta da borse, banca e alt;
    - Add **aggiunge**: una ricetta già in lista con lo stesso artigiano sale di
      quantità e tiene le sue scelte, il resto diventa righe nuove. Niente si
      toglie e niente si spedisce;
    - un artigiano che nel registro non sa più la ricetta si toglie, e con lui
      le scelte concordate con lui: la riga torna senza artigiano, e il
      messaggio lo dice;
    - al massimo 12 liste, nomi fino a 32 caratteri, senza distinguere
      maiuscole: lo stesso nome aggiorna (`ShoppingList:SaveList`).
19. Ancora il 27/12, dal video della prova: **i materiali arrivati sono del
    loro ordine.** L'artigiano aveva una fiala sola, arrivata per una Minor
    Mana Potion; un secondo ordine, Blackmouth Oil, aveva le fiale a carico
    suo. "Materials you provide" la contava sua, Craft diceva 1 sull'olio
    (`GetCraftableCount` guarda tutta la borsa) e il craft se l'è presa. La
    pozione è rimasta ferma: Craft spento, Refuse spento con un tooltip che
    parlava di cassetta, e nessun perché.
    - `Crafting:Reserved` tiene da parte, per ogni ordine aperto, quello che è
      arrivato fino a quanto serve ai craft che mancano. Le cose a carico
      dell'artigiano non si tengono: sono sue;
    - Craft si ferma a quanto basta la borsa **meno** quello degli altri
      ordini. Se si ferma a zero lo dice: "the Empty Vial in your bags is for
      another order", e Craft next passa all'ordine giusto;
    - "Materials you provide" conta in borsa solo quello libero;
    - la riga dell'ordine dice cosa mette l'artigiano ("you add 2 Empty
      Vial"), e in oro quante ne mancano. Era l'altra metà del problema:
      all'arrivo non si vedeva cosa toccava a lui (l'utente);
    - se un materiale arrivato non c'è più (usato fuori dall'addon), la riga lo
      dice in rosso, e così il tooltip di Refuse: riprenderlo, poi rifiutare.
20. Sempre il 27/12, dallo stesso giro: **una busta partita nel vuoto.**
    L'artigiano aveva la cassetta aperta, poi un mestiere ha chiuso la finestra
    della posta, e MAIL_CLOSED non è arrivato. Mail result l'ha spedita lo
    stesso: il server non ha risposto, la finestra è rimasta 20 secondi su
    "Sending..." senza dire niente, e intanto la cassetta riaperta ha rimesso
    in borsa la Minor Mana Potion allegata. Allegati spariti voleva dire
    "partita": l'ordine si è chiuso, la pozione è rimasta in borsa.
    - la cassetta è aperta solo se la finestra della posta è a schermo
      (`MailSend:IsMailboxOpen`), e il suo OnHide conta come chiusura. TSM la
      sposta fuori dallo schermo ma la lascia aperta;
    - allegati spariti valgono "partita" solo se nel frattempo la cassetta non
      si è chiusa né riaperta (`mailSession`): se no l'invio si ferma e la
      busta resta da spedire;
    - dopo 3 secondi senza risposta la riga dice che si aspetta il server;
    - un Mail result cliccato mentre la coda lavora parte nello stesso giro,
      invece di aspettare un altro clic;
    - alla cassetta la finestra resta su For others se in coda ci sono
      consegne: prima saltava su My list, e chi consegnava non vedeva cosa
      partiva;
    - non c'entrava la velocità: le due buste dopo sono partite nello stesso
      secondo. La posta non ha bisogno di pause come i sussurri addon.
    Dallo stesso video, "Search all" cercava 2 Oily Blackmouth su 4: le altre
    2 erano su un alt, tornate con la consegna in parte. È la regola del 26/12
    (banca e alt non si cercano), confermata dall'utente; ora la riga dopo
    Search all dice cosa ha lasciato fuori e perché.
21. Il 27/12 sera, dopo il video: **le buste che restano e quelle che
    tornano.** L'utente: "è più rilevante il caso di buste aperte e ordini
    gestiti che rimangono nella cassetta perché molti non le cancellano, poi
    più avanti metteremo noi l'autodelete".
    - Buste lette che restano: il codice le gestiva già (ogni busta conta una
      volta, `db.gone` per gli ordini usciti dalla History). Ora le prove lo
      dicono: tre aperture per parte su un ordine consegnato, un ordine uscito
      dalla History, un ordine segnato come ricevuto prima che arrivi la
      consegna. Niente ordini rifatti, niente righe in chat, niente da
      prendere, storia e stato uguali.
    - Buste tornate indietro (`wasReturned`): prima si saltavano. Blizzard
      offre Return solo finché dentro c'è qualcosa (`InboxItemCanDelete`), e
      rimanda da sé dopo 30 giorni una busta con gli oggetti ancora dentro. Ora
      (`OrderStore:RecordBounce`):
      - i materiali di un mio ordine tornati indietro: l'ordine si chiude come
        "Came back unopened", quello che doveva ancora partire non parte, e i
        materiali si riprendono da soli;
      - il risultato (o i materiali rimandati) di un ordine che ho fatto:
        l'ordine resta chiuso, la storia e la chat lo dicono, il pezzo torna in
        borsa da solo;
      - una busta tornata che non è di un ordine che conosco resta com'è.
    - Return a mano dell'artigiano (aggancio a `ReturnInboxItem`): è un
      rifiuto. Se tornano indietro tutte le buste di materiali l'ordine si
      chiude come rifiutato e rimandato; se ne torna solo una, lo dice la
      storia e l'ordine resta aperto (`OrderStore:RecordSentBack`).
    - Da provare in gioco: chi risulta mittente di una busta tornata. Si
      cerca l'ordine per id, e il nome serve solo a scegliere fra due ordini
      con lo stesso id.
    - Resta per dopo: la cancellazione automatica delle buste finite.
22. Il 28/12: **Ask, gli ordini di quello che non si spedisce.** Un
    incantamento non produce un oggetto, i due si devono incontrare, e per
    incontrarsi sono online: la busta arriverebbe dopo. L'utente ha scartato la
    prima idea, un Ask per ordine: "non posso fare un ordine bulk di N enchant
    senza dover whispare di continuo".
    - Nella scheda della ricetta un craft senza oggetto ha solo Order, che lo
      mette in lista e non manda niente. L'Ask lì non c'è più.
    - Sulle righe della Craft list, se l'artigiano è online, al posto di Send
      c'è **Ask (n)**: un clic chiede tutte le righe di quell'artigiano non
      ancora chieste, con una riga di chat e un ordine solo. Non servono né la
      cassetta né i materiali.
    - L'artigiano risponde una volta: Accept o Decline. Decline vale anche dopo,
      finché i materiali non sono arrivati.
    - Le righe restano in lista con i loro materiali, bloccate, finché non
      partono: **Given** dopo averli dati, o **Send** alla cassetta. La `x`
      ritira la richiesta e le righe restano. Quelle aggiunte dopo si chiedono a
      parte.
    - Artigiano offline: Send per posta, come prima. Artigiano senza l'addon:
      legge la chat, la riga dice "Asked in chat only" e si va avanti a mano.
    - **L'avviso.** L'utente: "altrimenti non se ne accorgerà mai". A chi
      riceve si apre una finestrella con Accept, Decline e Later, con un suono e
      una riga in chat; una alla volta, e in combattimento aspetta la fine.
      Messa via, la richiesta resta in For others, nel numero sul bottone e nel
      promemoria al login. Si spegne nelle opzioni (`orders.askPopup`), e resta
      la chat. A chi ha chiesto la risposta arriva in chat, con un suono.
    - **I messaggi** sono `ask`, `tell` e `ack`. Ogni ordine ha al più una cosa
      da dire, che resta scritta finché non torna l'ack: si riprova ogni 30
      secondi, 3 volte per ogni volta che l'altro è online, per 7 giorni.
      Riceverla due volte non cambia niente. Il prefisso è suo, fuori dal sync,
      e non si ferma in istanza. Si accetta solo dalla gilda.
    - **Mark as traded resta a mano:** non si sa ancora quando arriva
      `UNIT_SPELLCAST_SUCCEEDED` per un incantamento lanciato in uno scambio, e
      si rischia di contarne uno il cui scambio poi salta.
    - Il secondo passo, gli scambi riempiti dall'addon, è il punto 23.
23. Sempre il 28/12: **lo scambio che si riempie da solo.** Provato in gioco
    dall'utente: `ClickTradeButton` da un timer mette l'oggetto nella finestra.
    - Si apre uno scambio con l'artigiano che ha accettato: i materiali entrano
      nei sei posti, con le stesse regole della posta per le pile (`MailPlan`).
      Quello che non ci sta va nello scambio dopo.
    - Da solo solo se in borsa c'è tutto quello che l'ordine aspetta ancora. Se
      manca qualcosa la striscia lo dice, e un bottone mette quello che c'è.
    - **Non accetta mai.** Non usa il settimo posto, non toglie niente, e
      accettato lo scambio non tocca più niente.
    - Uno scambio è andato quando lo dice il gioco (`ERR_TRADE_COMPLETE`), o
      quando dalle borse è sparito quello che era nella finestra. Conta anche
      quello messo a mano.
    - Dato tutto, è il Given di prima, fatto da solo. Data una parte
      (`order.given`), la lista chiede solo il resto e l'artigiano lo sa
      (messaggio `gave`): non può più dire solo Decline, ha Refuse, che rimanda.
    - Si spegne nelle opzioni (`orders.fillTrades`): resta il bottone.
    - L'incantamento resta uno scambio a parte, uno per oggetto, e non lo tocca.
24. Il 29/12: **Ask per tutti i craft, e l'artigiano che consegna.** L'utente:
    "si potrebbe estendere a tutti gli ask".
    - Nella Craft list un Ask solo chiede tutto quello che si vuole da un
      artigiano online, oggetti e incantamenti insieme. Il bottone Ask della
      scheda della ricetta era stato tolto; è tornato lo stesso giorno (punto 25).
    - Alla cassetta, con i materiali di un oggetto in borsa, la riga ha **Send**:
      chi è lì con tutto pronto spedisce senza aspettare un sì.
    - Un ordine con dentro un incantamento si consegna a mano (`mode = "trade"`).
      Di soli oggetti, l'artigiano può anche spedirlo: il messaggio `mailed` lo
      dice a chi ha chiesto, e l'ordine lo chiude la busta quando arriva. Il
      risultato per un alt è un ordine a parte.
    - **Lo scambio con chi ha ordinato** si riempie con i pezzi finiti, da solo
      quando il Craft li ha contati per quell'ordine. Quelli già in borsa per
      conto suo si offrono con il bottone: altrimenti entrerebbero nello scambio
      in cui arrivano i materiali. Vale anche per gli ordini arrivati per posta.
    - Quello che è già dato (`order.handed`) non si dà e non si spedisce più.
    - **Gli incantamenti** si lanciano a mano, e la striscia dice quali mancano.
      Contano quando lo scambio va, non a lancio finito: se salta, niente. Il
      segnale del lancio può arrivare prima o dopo la chiusura, e valgono tutti
      e due.
    - Dato tutto, l'ordine **si chiude da solo**: è il Mark as traded di prima.
      Per un incantamento servono due prove: lo scambio andato secondo il gioco,
      e l'incantamento in sospeso letto quando si è accettato. Se ne manca una
      si conta come un craft qualunque, e chiude l'artigiano.
25. Il 29/12: **Ask torna nella scheda della ricetta, e quello della Craft list si
    chiama Request.** L'utente temeva che far passare tutto per Order non
    piacesse, e aveva ragione: Ask è un clic, è una domanda senza impegno e la
    legge anche chi non ha l'addon.
    - Scheda della ricetta, per ogni craft, incantamenti compresi: **Ask**
      sussurra in chat come nella 0.3.0, **Order** mette in lista.
    - Craft list: **Request (n)** è l'Ask dei punti 22 e 24. Nel codice e nei
      messaggi fra addon il nome resta ask (`OrderAsk`).
26. Il 29/12: **meno cose da scrivere e da cercare.** L'utente ha chiesto degli
    acceleratori; questi sono i tre scelti.
    - **Link in chat** (`Addon.ChatLink`, in `UI/Style.lua`): `[Open orders]` e
      `[Open craft list]` al posto di "/rr orders" e "/rr list" da battere. È il
      tipo di link `addon` del gioco, che passa da `EventRegistry`.
    - **Dov'è l'altro**: nella finestrella, nel tooltip delle righe e accanto al
      nome in For others. Viene dal roster di gilda. Un roster nuovo fa rifare
      le cache delle ricette, quindi si chiede solo quando il giocatore apre la
      finestra o guarda una riga, con un ordine chiesto con Request aperto, e al
      più ogni 30 secondi (`OrdersFrame.FreshenZones`).
    - **Un clic sulla riga** scrive all'altro, come sul nome nella scheda della
      ricetta. Offline non apre niente.
    - **Due tasti** (`Bindings.xml`), vuoti di base: il registro e la Craft list.
    - Scartato: Invio per accettare dalla finestrella, che può comparire mentre
      si gioca. Rimandati: un tasto per Craft, da provare prima in gioco, e il
      clic destro su Order per chiedere subito quel craft solo.
27. Il 29/12: **il tutorial a fumetti** (`UI/Tutorial.lua`). Gli ordini sono
    utili ma macchinosi per chi li vede la prima volta, e l'idea dei fumetti è
    dell'utente. Due, perché servono a persone diverse.
    - **Base**, cinque in fila alla prima apertura, solo per chi installa
      l'addon adesso: mestieri, ricerca, chi crafta, preferiti (chiesti
      dall'utente), Collection. Che sia nuovo lo decide `Data:OnInitialize`,
      prima che AceDB crei i dati.
    - **Ordini**, per tutti e uno alla volta, quando serve: Order, Request,
      Send alla cassetta, Craft in For others. Fatta la cosa, il suo fumetto non
      esce più. Accettata la prima richiesta dalla finestrella si apre For
      others, solo quella volta.
    - Il **"?"** della finestra principale ripassa l'uno o l'altro, in fila.
    - Mai in combattimento, mai due insieme. Visto vale per tutto l'account.
    - Non `HelpTip` di Blizzard: i suoi fumetti sono condivisi con il resto
      dell'interfaccia, e con il gamepad non si vedono.
    - Scartato: un segno accanto a chi ha una versione con gli ordini. La busta
      si legge in chiaro e Request parte anche in chat, quindi un ordine arriva
      a tutti; il segno avrebbe fatto credere il contrario (l'utente).
    - Se con i fumetti ci si blocca ancora, il passo dopo è ordinare dalla
      scheda della ricetta senza passare dalla Craft list.
