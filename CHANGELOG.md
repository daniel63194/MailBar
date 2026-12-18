# Novità

## 1.3.0

MailBar è gratuita: niente più periodo di prova né chiavi di licenza.

- Tolti il periodo di prova di 14 giorni, la schermata di fine prova, la scheda *Licenza*
  nelle impostazioni e il pulsante «Acquista MailBar». Non si blocca più nulla: tutte le
  funzioni restano disponibili.
- Tolti dal progetto lo strumento che emetteva le chiavi e la coppia di chiavi che le
  firmava: il repository non contiene segreti.
- Gli aggiornamenti si possono pubblicare con le release di GitHub: `UPDATE_FEED_URL` punta
  all'`update.json` allegato all'ultima release (vedi il README).
- README: come scaricarla da GitHub, come aprirla la prima volta e come pubblicare il
  progetto e le versioni nuove, con una schermata in apertura.
- Schermate rifatte senza la prova. La modalità che le disegna usa l'icona vera dell'app e,
  con `MAILBAR_SNAPSHOT_SCALE=2`, le disegna nitide anche su un Mac senza schermo Retina.

## 1.2.0

Leggere e rispondere senza uscire dalla barra dei menu.

**Nuove funzioni**

- **Messaggi formattati.** I messaggi HTML si vedono come li ha impaginati il mittente, con le
  immagini che portano con sé. Le immagini prese da internet restano nascoste finché non lo
  decidi (per un messaggio, per un mittente, per tutti); i link che mostrano un indirizzo e ne
  aprono un altro vengono segnalati. Il testo semplice resta disponibile, per tutti i messaggi
  o per uno solo.
- **Risposta dentro MailBar.** Rispondi e Rispondi a tutti si scrivono sotto il messaggio, con
  i destinatari in chiaro; ⌘↩ invia. Chi invia è Mail, dall'account che ha ricevuto il
  messaggio.
- **Annulla dopo l'invio** (5 secondi; 0, 10 o 30 a scelta), e Annulla anche per Archivia e
  Sposta nel Cestino.
- **Bozze.** Ciò che scrivi resta salvato finché non è inviato o eliminato; filtro Bozze;
  avviso chiaro, anche nell'icona, se una risposta non è partita.
- **Aggiorna tirando la lista** verso il basso.
- **Gesti del trackpad:** scorri una riga per archiviare o segnare come letto (azioni a
  scelta), scorri verso destra per tornare alla lista, pizzica per ingrandire.
- Dimensione della finestra a scelta: compatta, media o grande.
- «Continua in Mail» per finire una risposta nella finestra di Mail, con il testo già inserito.
- Ingrandisci, Riduci e Dimensioni reali anche senza trackpad: ⌘+, ⌘−, ⌘0 e il menu ⋯ del
  messaggio.

**Sicurezza e solidità**

- Nessuna risposta parte senza un tuo «Invia»: né uscendo dall'app (nemmeno mentre MailBar
  ti sta chiedendo che cosa farne), né se il Mac va in stop, né tenendo premuto un tasto. La
  prima volta MailBar chiede conferma.
- Il tempo per annullare è garantito: archiviare o cestinare il messaggio a cui hai appena
  risposto non fa partire prima la risposta; lo spostamento aspetta l'invio.
- Se MailBar viene chiuso dopo «Invia» e prima della consegna a Mail (fine sessione,
  spegnimento, interruzione improvvisa), alla riapertura la bozza è segnata «Non inviata».
- Prima di inviare, MailBar controlla dentro Mail che destinatari e mittente siano quelli
  mostrati; se non lo sono, non invia e apre la risposta in Mail.
- Tre esiti sempre distinti: inviata, non inviata (con il motivo), oppure «Mail non ha detto»:
  in quel caso si chiede di controllare la casella Inviata prima di riprovare.
- Un messaggio con una risposta non inviata non si può archiviare o cestinare per errore.
- Una bozza appartiene a un solo messaggio. L'identificativo di un messaggio (Message-ID) lo
  sceglie chi lo scrive, e chiunque può spedirne un altro con lo stesso: la bozza non compare
  sotto quell'altro messaggio, non si apre da lì e non parte verso il suo mittente. Anche le
  due copie della stessa mail arrivata su due account sono trattate una per una.
- Una risposta che «potrebbe essere già partita» resta segnata così anche se un secondo
  tentativo fallisce di sicuro: prima di ogni nuovo invio MailBar continua a chiedere conferma.
- I due appunti su cui si regge l'invio («Invia è stato premuto», «potrebbe essere partita»)
  vengono scritti fino al disco, non solo nella memoria del sistema; e se uscendo le bozze non
  si possono salvare (disco pieno), MailBar riprova e poi lo chiede invece di perderle in
  silenzio.
- Se sullo stesso Mac un'altra persona ha Mail aperto, MailBar non lo scambia più per il tuo
  (e non riavvia il tuo Mail a ogni aggiornamento).
- Una bozza che non si riesce a leggere non nasconde più le altre; le copie messe da parte
  sono segnalate nelle Impostazioni e si cancellano con «Elimina le bozze».
- Le immagini di un «mittente di fiducia» si caricano da sole solo se a confermare il
  mittente è il tuo fornitore di posta, non il messaggio stesso. Il verdetto del fornitore
  viene letto anche quando è scritto su più righe (iCloud) o riporta solo le firme DKIM.
- La notifica di una risposta non partita non mostra nomi né testo.
- Il contenuto HTML è mostrato in una vista isolata: nessuno script, nessuna connessione senza
  consenso, niente cookie. Prima del primo messaggio la vista controlla su sé stessa che le
  protezioni siano attive, e altrimenti non mostra nulla. I messaggi indesiderati restano in
  testo semplice.
- Un messaggio costruito apposta non può più bloccare l'app: le due domande che MailBar si fa
  su ogni messaggio («scaricherebbe immagini?», «ha colori suoi?») ora richiedono un tempo
  proporzionale alla sua lunghezza, qualunque cosa contenga (prima certi schemi di spazi o di
  tag mai chiusi potevano tenerla ferma per minuti).
- L'avviso sui link ingannevoli non si aggira più aggiungendo una parola, una freccia o del
  testo invisibile accanto all'indirizzo mostrato, e dice quale sito il link finge di essere.
  Degli indirizzi lunghi si vede sempre la fine, che è la parte che dice di chi sono.
- Il controllo dei link non si aggira più con un indirizzo scritto in modo insolito (con
  { } | o un % isolato), con l'indirizzo messo nel testo alternativo di un'immagine o in un
  campo, o con un nome di sito dai punti finti (․ ． 。 e i punti di altre scritture, come
  quelli siriaci o lisu) o dalle lettere larghe. Se MailBar non riesce a leggere che cosa
  mostra un link, prima di aprirlo lo dice e chiede conferma.
- Il controllo dei link legge le parole come sono disegnate: un indirizzo spezzato da spazi
  (anche subito dopo i punti) o disegnato lettera per lettera, mostrato in un ordine diverso
  da quello in cui è scritto, attaccato a parole giapponesi o cinesi senza spazio, o disegnato
  dal foglio di stile del messaggio (virgolette, contatori, punti di un elenco, anche in uno
  stile di numerazione del messaggio) viene riconosciuto, e l'avviso nomina il sito che si
  vede. Un link che non mostra parole sue si legge dalle parole che un lettore vede disegnate
  sopra di esso: testo, segni di un elenco, campi di un modulo, testo al posto di un'immagine,
  ombre proiettate. Un link scritto al contrario a forza, o troppo lungo da misurare con
  caratteri che invertono la scrittura, viene segnalato prima di aprirlo.
- Meno falsi allarmi: un nome di file usato come testo del link (IMG_1234.HEIC, budget.numbers,
  slides.key, setup.dmg) non è più scambiato per un sito; un indirizzo email nel testo viene
  riportato per intero nell'avviso. Il testo alternativo di un'immagine conta solo quando
  l'immagine non è mostrata (il logo di una newsletter non fa più scattare l'avviso); un link
  lungo più di 600 parole non viene più segnalato per la sola lunghezza; un indirizzo che
  contiene insieme caratteri come | { } e codici %XX (frequente nei link delle newsletter) non
  risulta più «non verificabile». Si aprono subito anche i link senza parole (un campione di
  colore, un banner sopra un'immagine di sfondo, una scheda prodotto coperta da un link), i
  link vicini a un carattere che rovescia la scrittura ma è chiuso prima del link, sta in un
  altro paragrafo o in un riquadro a sé (il nome di chi ha messo «mi piace»), o la scrive da
  sinistra a destra, e quelli sottolineati con una sfumatura. Il punto fermo giapponese e
  cinese dopo una parola latina («詳しくはWeb。») non è più preso per il punto di un sito, e un
  indirizzo lungo che va a capo resta una parola sola. Le parole cinesi, giapponesi, coreane o
  thai attaccate a un indirizzo e le particelle ebraiche col trattino («ב-») non sono più prese
  per parte del sito; le lettere spaziate di un titolo e «www.» a fine frase non formano più un
  sito finto; gli spazi stretti di alcuni caratteri (Georgia, Times, i caratteri condensati,
  le spaziature negative dei titoli) e le righe molto strette non fanno più leggere male un
  link, mentre uno spazio ridotto a un filo, anche con caratteri stretti o larghezze speciali,
  non separa più le parti di un indirizzo; il testo nascosto di un'anteprima non conta più come
  scritto sopra un logo; un'icona non diventa più «non verificabile» per un'etichetta ruotata
  altrove nella pagina o per una pagina molto lunga.
- La citazione di un messaggio formattato contiene ciò che si leggeva sullo schermo: il testo
  reso invisibile nei modi più comuni (dimensione zero o quasi, bianco su bianco anche scritto
  con colori di altri spazi, trasparente anche a strati, ritagliato, mascherato, sfocato, oltre
  il bordo del riquadro che lo contiene, fuori pagina, dipinto con una sfumatura invisibile o
  che non copre le parole, schiarito da un filtro,
  o visibile solo nella sua ombra proiettata lontano) non finisce nella risposta, mentre il
  testo chiaro su un riquadro quasi nero sì, e così le parole bianche con un contorno, un'ombra
  scura o un alone, e le parole sottolineate o evidenziate con una sfumatura.
- Il controllo dei link misura gli spazi come sono disegnati, con il carattere vero: anche
  quando un margine negativo, la spaziatura di una sola lettera, l'ingrandimento o lo zoom del
  messaggio, uno stile della prima riga o un riquadro tagliato li chiudono o li aprono, quando
  uno spazio doppio è disegnato come uno solo e quando l'indirizzo va a capo a metà. Legge le
  parole disegnate sopra un link vuoto anche da un riflesso, dall'etichetta di un elenco a
  discesa, dal foglio di stile del riquadro che contiene il link o dietro centinaia di
  elementi vuoti, e gli stili di numerazione dal nome scritto con caratteri di escape. Un link
  con troppo da leggere in tempo utile (decine di migliaia di parole o di commenti) o scritto
  in un altro verso al suo interno viene mostrato prima di aprirlo invece di passare. Il punto
  fermo cinese tra un nome e un dominio in minuscolo («paypa1。com») conta come punto.
- Meno falsi allarmi con i caratteri alti a corpo grande (PingFang, Monaco, Avenir), le
  maiuscole spaziate, i caratteri condensati o con larghezze giapponesi proporzionali, anche
  nel messaggio rimpicciolito per entrare nel pannello, e con un indirizzo preceduto senza
  spazio da parole cinesi, giapponesi, coreane o thai («请访问example.cn。»).
- La citazione lascia fuori anche il testo spostato oltre un riquadro che lo taglia (pure se
  posizionato, o se il riquadro contiene il proprio disegno), mascherato in base alla
  luminosità, ritagliato a un filo o da una forma fuori dal riquadro, ritagliato, mascherato o
  filtrato da un elemento vuoto del messaggio, o fuso nel bianco; tiene invece il testo che si
  vede nel margine interno di un riquadro alto zero (le didascalie dei video incorporati).
- Un messaggio di testo fatto di migliaia di righe «>» non blocca più l'app per secondi ogni
  volta che lo apri.
- La conferma che una risposta è partita non dipende più soltanto dal fatto che Mail la tolga
  dai messaggi in scrittura (in una prova su posta vera Mail ha tenuto in elenco un messaggio
  che aveva già consegnato): vale anche il segno «risposto» che Mail mette sul messaggio
  originale quando la risposta parte, e l'attesa copre il suo «Annulla invio». MailBar dice
  che Mail sta trattenendo una risposta solo se la risposta compare davvero sullo schermo in
  Mail; altrimenti la segna «Non confermata» e chiede di guardare nella casella Inviata prima
  di rimandarla, invece di dire che non è partita.
- Con un solo account scelto, il filtro Bozze mostra anche la bozza di un altro account che
  impedisce di rispondere a una copia dello stesso messaggio (prima l'avviso rimandava alle
  Bozze, che restavano vuote).
- Un messaggio arrivato nello stesso secondo di un altro e identico a lui in tutto (una copia
  di lista, un falso) non eredita la bozza scritta per l'altro quando quello lascia la
  casella.
- Cliccare la notifica di un nuovo messaggio apre quel messaggio, anche se un altro con lo
  stesso identificativo ha una risposta in sospeso o se il messaggio è già uscito dalla lista
  dei recenti; lo stesso per «Segna come letto» e «Ricordamelo» (Mail viene interpellato per
  numero e agisce solo se sotto quel numero c'è ancora quel messaggio). Vale per le notifiche
  arrivate da questa versione in poi; se il messaggio non si trova più, un avviso lo dice.
- Una notifica della versione precedente su una mail arrivata a due tuoi account (un alias,
  una lista) apre la copia dell'account scelto, o la più recente, invece di niente; un
  promemoria della versione precedente apre il suo messaggio e non un altro identico.
- Aprire da un promemoria o da una notifica un messaggio uscito dalla lista lo segna come
  letto in Mail, come gli altri, se l'opzione è attiva.
- Se Mail rinumera un messaggio proprio mentre MailBar aggiorna la lista, la risposta scritta
  per quel messaggio non resta più bloccata sotto il numero vecchio.
- La barra in cima alla lista nomina chi riceve davvero una risposta non partita (l'indirizzo
  a cui è stata inviata, o quante persone con Rispondi a tutti), come la riga «A:»; finché il
  messaggio non è letto la riga «A:» dice «…» invece di un nome che potrebbe non essere il
  destinatario. Ogni risposta che la barra conta si ritrova nel filtro Bozze («Mostra» toglie
  anche una ricerca in corso, che ne nasconderebbe alcune), e il numero accanto al filtro è lo
  stesso.
- Se Mail non riesce a elencare la casella (molto grande, o occupata), MailBar riceve
  comunque ciò che hai letto o contrassegnato in Mail, e non prende per eliminato un messaggio
  solo perché Mail in quel momento non risponde.
- Dopo un'uscita in cui le bozze non si potevano salvare, rispondendo «Non uscire» MailBar
  riprova da sé appena il disco ha di nuovo spazio.
- Il pulsante «Carica immagini» compare anche per immagini scritte nei modi meno comuni
  (<image>, riferimenti con zeri davanti, caratteri di escape nello stile, «https:» senza
  barre): prima restavano nascoste senza modo di caricarle.
- Nella riga «A:» della risposta un nome che contiene a sua volta un indirizzo non viene
  mostrato: resta l'indirizzo vero. Un nome scritto «Cognome, Nome» compare tra virgolette,
  come un nome solo. La barra «Invio a … tra 5 secondi» e la domanda all'uscita nominano chi
  riceve davvero la risposta, allo stesso modo: l'indirizzo di «Rispondi a» se il messaggio ne
  indica uno, quante persone con Rispondi a tutti.
- «Non inviata» e «Non confermata» non si confondono mai, nemmeno nella barra in cima alla
  lista quando le risposte in sospeso sono più d'una, né per VoiceOver.
- Ai messaggi crittografati si risponde da Mail, e il loro testo non viene mai citato in una
  risposta in chiaro. Lo stesso vale per i messaggi che MailBar non ha potuto leggere da sé
  o per intero: li mostra come li legge Mail, ma non li cita.
- I messaggi si aprono più in fretta: MailBar legge il messaggio originale invece di chiedere
  a Mail il testo già elaborato (che per certe newsletter richiedeva fino a dieci secondi).

**Per chi sviluppa**

- Nei test, nella modalità dimostrativa e nell'auto-test il collegamento con Mail è sigillato:
  nessuna prova può inviare o toccare posta vera.
- L'auto-test dell'interfaccia ora scrive e «invia» una risposta, apre un messaggio
  formattato nella vista vera e usa gesti del trackpad simulati: tirare la lista (anche
  riprendendo la tirata indietro), scorrere una riga, tornare alla lista da un messaggio.
- La modalità dimostrativa e i test tengono le loro impostazioni solo in memoria: non
  scrivono più nulla nella cartella Preferenze.
- `Tools/live-reply-test.sh`: prova dal vivo dell'invio verso sé stessi, da lanciare a mano.
  Eseguita su un account vero: la risposta è partita dal percorso dell'app, confermata in
  circa 2 secondi, ed è arrivata con mittente, destinatario, «Re:», filo e accenti giusti.
  Lo strumento non rende più visibile il messaggio di prova quando Mail tarda a toglierlo
  dall'elenco (decide se è arrivato), e con `--marker` risponde al messaggio di prova di una
  prova precedente senza mandarne un altro.
- `Tools/read-check.sh`: controllo in sola lettura sulla posta vera, che stampa soltanto
  numeri (messaggi letti, tempi, mittenti confermati dal fornitore).
- Un test impedisce di dare a una variabile di uno script il nome di una parola di AppleScript
  o di Mail: uno script così si compila e fallisce solo quando gira.
- L'auto-test tiene acceso lo schermo mentre gira, riparte dalla cima della lista prima di
  provare il gesto per aggiornare e, se lo schermo si spegne o viene bloccato a metà, lo
  scrive nel resoconto invece di dare errori che non dipendono dall'app; lo stesso se
  qualcuno usa il Mac mentre gira (un'altra app può prendere la tastiera, un clic fuori
  chiude il pannello).
- Un test sottopone migliaia di messaggi HTML troncati in ogni punto o alterati a caso alle
  domande che MailBar si fa su ogni messaggio e al controllo dei link: nessuno deve bloccarla.
- Corretti due difetti minori dell'interfaccia: passando da un messaggio al successivo senza
  tornare alla lista il pizzico non ingrandiva più il testo, e la vista di un messaggio chiuso
  restava in memoria dopo aver scritto una risposta.
- Lo sfondo di un messaggio aperto ha di nuovo lo stesso colore della lista (in una versione
  di prova era un po' più scuro in chiaro e più chiaro in scuro).
- Gesti: una tirata per aggiornare ripresa indietro restituisce subito lo scorrimento alla
  lista; una parte del messaggio che comincia a scorrere di lato più tardi (immagini arrivate
  dopo, finestra più stretta) viene riconosciuta, e qualche pixel di troppo o un riquadro
  nascosto non tolgono più lo scorrimento per tornare alla lista.
- Tastiera: Esc chiude la domanda di conferma prima dell'invio e l'avviso sui link sospetti
  senza uscire dal messaggio; nella domanda all'uscita Esc vale «Non uscire».
- Italiano rivisto: «Tutti gli account», «In arrivo», «ad Ada», niente verbi in prima persona
  nelle domande, testo della barra delle bozze che va a capo invece di essere tagliato.

## 1.1.0

Riscrittura completa: da prototipo a prodotto.

**Nuove funzioni**

- Codici di verifica riconosciuti e copiabili con un clic, anche direttamente dalla notifica o
  in automatico all'arrivo.
- «Ricordamelo»: nascondi un messaggio fino a più tardi, stasera, domani o lunedì prossimo.
- VIP e mittenti silenziati, per indirizzo o per dominio.
- Filtri (Tutti, Non letti, VIP, Contrassegnati, Posticipati) e ricerca nei messaggi recenti.
- Notifiche a scelta (niente, VIP e codici, tutto), ore di silenzio, pausa di un'ora, azioni
  nella notifica.
- Scorciatoia globale per aprire MailBar (⌃⌥M, modificabile) e uso completo da tastiera.
- Anteprima del testo in ogni riga, azioni rapide al passaggio del mouse, menu del clic destro.
- Nel messaggio: link cliccabili, messaggi citati richiudibili, elenco degli allegati,
  annullamento dell'iscrizione alle mailing list, messaggio precedente/successivo.
- Archivia, Segna tutti come letti, Nuovo messaggio.
- Finestra di benvenuto, finestra Impostazioni, apertura al login.
- Italiano e inglese; tema chiaro e scuro; icona dell'app.
- Prova di 14 giorni e chiavi di licenza offline.
- Controllo degli aggiornamenti su richiesta.

**Correzioni e solidità**

- La lista si apre all'istante: i messaggi recenti restano in memoria sul Mac e vengono solo
  aggiornati, invece di essere riletti da capo ogni volta.
- Niente più blocchi di Mail con caselle da decine di migliaia di messaggi.
- La firma dell'app non si rompe più dopo l'uso (gli script sono ora file di testo).
- Stati chiari quando Mail è chiuso, manca il permesso o un account non risponde.
- Una sola copia di MailBar alla volta.

**Per chi sviluppa**

- Build universale (Apple silicon e Intel), runtime protetto, pacchetto DMG, notarizzazione.
- 51 test automatici e un test dell'interfaccia con posta finta (24 controlli).
- Modalità dimostrativa per schermate e video.

## 1.0.0

- Prima versione: i messaggi di Mail nella barra dei menu, lettura del singolo messaggio,
  risposta e inoltro, scelta dell'account.
