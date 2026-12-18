# MailBar

La posta dell'app Mail di macOS, a un clic nella barra dei menu: leggi, rispondi, archivia e
cestina senza aprire Mail. Gratuita, senza periodo di prova né chiavi da inserire.

<p align="center"><img src="Screenshots/01-lista.png" width="440" alt="La lista dei messaggi di MailBar"></p>

- **Versione:** 1.3.0
- **Richiede:** macOS 14 o successivo, l'app Mail di Apple con almeno un account
- **Processori:** Apple silicon e Intel (build universale)
- **Lingue:** italiano e inglese

MailBar non si collega ai server di posta: chiede i messaggi a Mail, che deve essere aperto
(c'è un'opzione per aprirlo da solo in background). Per questo funziona con qualsiasi account
già configurato in Mail, senza password da inserire.

---

## Per iniziare

**Scaricala:** dalla pagina *Releases* del repository prendi `MailBar-1.3.0.dmg`, aprilo e
trascina MailBar in Applicazioni. Questa build non è firmata con un Developer ID di Apple,
quindi la prima volta macOS non la apre: vai in *Impostazioni di Sistema › Privacy e
sicurezza*, in fondo alla pagina scegli **Apri comunque** e conferma. Basta una volta.

**Oppure compilala:** con Xcode installato, `./build.sh` crea `MailBar.app` nella cartella del
progetto (vedi *Per chi sviluppa*).

Al primo avvio macOS chiede il permesso di controllare Mail: scegli **Consenti**. Se l'hai
negato per sbaglio, si riattiva in *Impostazioni di Sistema › Privacy e sicurezza ›
Automazione › MailBar*.

- **Clic** sull'icona: apre la lista dei messaggi.
- **Clic destro** (o ctrl-clic): menu con account, aggiornamento, pausa delle notifiche,
  impostazioni, esci.
- **⌃⌥M** da qualsiasi app: apre MailBar (la scorciatoia si cambia in Impostazioni › Generali).

## Cosa fa

**Lista**

- I messaggi più recenti di ogni account (20 per account; si può cambiare), con mittente,
  oggetto, anteprima e ora.
- **Tutti gli account** oppure uno solo, dal titolo in alto o dal menu del clic destro.
- Filtri: Tutti, Non letti, VIP, Contrassegnati, Posticipati e, quando ce ne sono, Bozze.
- **Tira la lista verso il basso** per controllare la nuova posta; **scorri una riga** di lato
  per archiviarla o segnarla come letta (vedi *Gesti del trackpad*).
- Ricerca tra i messaggi recenti (mittente, oggetto, anteprima).
- Azioni rapide passando il mouse su una riga, e menu completo con il clic destro.
- **Segna tutti come letti**, con conferma.

**Messaggio**

- Si legge dentro MailBar **così come l'ha impaginato il mittente** (HTML, con le immagini
  che il messaggio porta con sé), oppure come testo semplice: si sceglie in Impostazioni ›
  Messaggi e, per il singolo messaggio, dal menu ⋯.
- Le immagini prese da internet restano **nascoste** finché non lo decidi tu: caricarle dice
  al mittente che hai aperto il messaggio. Si possono caricare per un messaggio, sempre per un
  mittente, o sempre per tutti.
- Un link che mostra un indirizzo ma ne apre un altro viene segnalato prima di aprirlo.
- **Rispondi** e **Rispondi a tutti** si scrivono dentro MailBar, sotto il messaggio (vedi
  *Rispondere da MailBar*). Inoltra e Nuovo messaggio aprono la finestra di Mail.
- Link cliccabili, messaggi citati richiudibili, elenco degli allegati, pulsante per annullare
  l'iscrizione alle mailing list.
- Archivia, Sposta nel Cestino (con **Annulla** per qualche secondo), letto/non letto,
  contrassegno, Apri in Mail.

**Le funzioni che la distinguono**

- **Codici di verifica.** Quando arriva un codice di accesso MailBar lo riconosce: lo copi con
  un clic dalla lista, dal messaggio o dalla notifica; se vuoi, finisce negli appunti appena
  arriva.
- **Ricordamelo.** Nascondi un messaggio fino a tra 1 ora, tra 3 ore, stasera (18:00), domani
  mattina (9:00) o lunedì prossimo (9:00). Alla scadenza torna in cima alla lista con una
  notifica. In Mail non cambia nulla.
- **VIP e mittenti silenziati.** Per indirizzo (`nome@esempio.it`) o per dominio
  (`@esempio.it`). I VIP hanno una stella e un filtro; i silenziati spariscono da MailBar ma
  restano in Mail.
- **Notifiche su misura.** Niente, solo VIP e codici, oppure tutta la posta nuova; ore di
  silenzio (di notte passano solo i codici); pausa di un'ora dal menu; azioni direttamente
  nella notifica (Segna come letto, Ricordamelo tra 1 ora, Copia il codice).
- **Numero accanto all'icona** a scelta: i nuovi dall'ultima volta che hai guardato, tutti i
  non letti, oppure niente.

## Rispondere da MailBar

Premi **R** (o **A** per rispondere a tutti) su un messaggio aperto: sotto il messaggio compare
lo spazio per scrivere, con i destinatari in chiaro. **⌘↩** invia.

- **Chi invia è Mail**, dall'account che ha ricevuto il messaggio: MailBar gli consegna il
  testo e controlla che Mail lo abbia preso. La risposta finisce nella casella Inviata di Mail
  come tutte le altre.
- **Annulla dopo l'invio.** Dopo «Invia» MailBar aspetta 5 secondi (0, 10 o 30 a scelta) prima
  di consegnare la risposta: in quel tempo **Annulla** o ⌘Z la riportano in scrittura. Se in
  Mail hai attivato il suo «Annulla invio», quel ritardo si aggiunge. Se intanto archivi o
  cestini il messaggio a cui hai risposto, il tempo per annullare resta tutto tuo: il
  messaggio sparisce dalla lista, ma Mail lo sposta solo dopo che la risposta è partita; se
  annulli l'invio, il messaggio torna al suo posto.
- **Niente parte per sbaglio.** La prima volta in assoluto MailBar chiede conferma. Se esci
  mentre una risposta aspetta, MailBar chiede che cosa farne (inviarla subito, tenerla come
  bozza o non uscire; Esc vuol dire «Non uscire») e finché non rispondi non invia nulla. Se il
  Mac va in stop, se chiudi la sessione o spegni, o se MailBar si interrompe mentre una
  risposta aspetta, la risposta **non parte**: resta come bozza segnata «Non inviata» e
  MailBar te lo dice, anche alla riapertura successiva. Lo stesso se il disco è pieno e
  MailBar non riesce a prendere nota della risposta: non la invia.
- **Le bozze.** Quello che scrivi resta salvato sul Mac finché non è stato inviato o eliminato.
  Un messaggio con una risposta in sospeso ha l'etichetta «Bozza» («Non inviata» se l'invio
  non è riuscito, «Non confermata» se Mail non ha detto se l'ha inviata), e il filtro Bozze
  le raccoglie tutte. Un messaggio con una risposta non inviata non può essere
  archiviato o cestinato per errore. Una risposta eliminata si può riprendere per qualche
  secondo con **Annulla**. Una bozza appartiene al messaggio sotto cui l'hai scritta e a
  nessun altro: se nella posta c'è un secondo messaggio con lo stesso identificativo (la
  stessa mail arrivata su due account, o un messaggio che ne imita un altro), la bozza non
  compare sotto quello e non può partire verso il suo mittente.
- **Tre esiti, mai confusi.** Inviata; «Non inviata», di sicuro, con il motivo; oppure «Non
  confermata», quando Mail non ha detto se l'ha inviata: in quel caso MailBar ti chiede di
  guardare nella casella Inviata prima di riprovare, e per inviare di nuovo chiede conferma. Quel segno resta finché la
  risposta non parte di sicuro o non la elimini: anche se nel frattempo ne riscrivi il testo
  da capo, e anche se un secondo tentativo fallisce (quello non dice nulla del primo).
- **Continua in Mail** (menu ⋯) apre la stessa risposta nella finestra di Mail con il testo
  già inserito, per aggiungere allegati, formattazione o un altro mittente.
- Ai messaggi **crittografati** si risponde da Mail, perché la risposta resti crittografata.
  A un messaggio troppo grande perché MailBar lo legga per intero (oltre 4 MB), o che
  MailBar non è riuscito a leggere da sé, si può rispondere, ma senza citarlo: MailBar non
  cita ciò che non ha potuto controllare.

Limiti di questo modo di inviare, da conoscere:

- La risposta è in **testo semplice**, senza allegati.
- Mail tratta come *citazione* il testo che riceve da un'altra app. Quasi tutti i programmi di
  posta mostrano la risposta normalmente; alcuni la mostrano rientrata, o con «>» davanti a
  ogni riga nella versione solo testo. È un comportamento di Mail (noto ad Apple dal 2022) che
  MailBar non può cambiare. Se per un messaggio conta l'aspetto, usa **Continua in Mail**.
- La firma predefinita di Mail, se c'è, finisce in fondo al messaggio, dopo il testo citato.

## Gesti del trackpad

| Gesto | Effetto |
|---|---|
| Tirare la lista verso il basso | Controlla la nuova posta |
| Scorrere una riga verso destra | Segna come letto / non letto |
| Scorrere una riga verso sinistra | Archivia (con Annulla) |
| Scorrere verso destra in un messaggio | Torna alla lista |
| Pizzicare in un messaggio | Ingrandisce o riduce (anche ⌘+ / ⌘−, o dal menu ⋯) |

Le due azioni sulle righe si scelgono in *Impostazioni › Messaggi › Trackpad* (letto, contrassegno,
archivia, cestino, oppure niente). Ogni gesto ha il suo equivalente da tastiera e da menu.
Lo scorrimento per tornare alla lista segue l'impostazione di sistema «Scorri tra le pagine».
In un messaggio formattato che hai ingrandito, che è troppo largo per stare nella finestra o
che contiene una parte che scorre di lato per conto suo (una tabella larga), lo scorrimento
laterale sposta la pagina: alla lista si torna con Esc o con il pulsante «In arrivo».
Se quella parte si allarga dopo, quando arrivano le immagini o la finestra si restringe,
MailBar se ne accorge. Se tiri la lista per aggiornare e poi cambi idea e torni su, la lista
riprende a scorrere senza che tu debba sollevare le dita.

## Scorciatoie da tastiera

| Nella lista | |
|---|---|
| ↓ / ↑ oppure J / K | Messaggio successivo / precedente |
| ↩ oppure → | Apri il messaggio evidenziato |
| / oppure ⌘F | Cerca |
| Esc | Cancella la ricerca |
| ⌘R | Aggiorna |
| U | Letto / non letto |
| E | Archivia |
| ⌫ | Sposta nel Cestino |

| Nel messaggio | |
|---|---|
| Esc oppure ← | Torna alla lista |
| ↓ / ↑ oppure J / K | Messaggio successivo / precedente |
| R (o ⌘R) | Rispondi, dentro MailBar |
| A (o ⇧⌘R) | Rispondi a tutti, dentro MailBar |
| ⌘↩ | Invia la risposta |
| Esc (mentre scrivi) | Metti via la risposta: resta come bozza |
| Esc (con una domanda aperta) | Chiude la domanda senza fare nulla: conferma d'invio, link sospetto |
| ⌘+ / ⌘− / ⌘0 | Ingrandisci / riduci / dimensioni reali |
| ⌘Z | Annulla l'invio in attesa, l'archiviazione o l'eliminazione appena fatta |
| F (o ⇧⌘F) | Inoltra |
| U (o ⇧⌘U) | Letto / non letto |
| ⇧⌘L | Contrassegna |
| E (o ⌃⌘A) | Archivia |
| ⌫ | Sposta nel Cestino |

## Privacy

MailBar non ha server né account e non raccoglie statistiche. L'unica connessione a internet
che può fare è il controllo degli aggiornamenti, solo quando premi **Cerca aggiornamenti** e
solo se hai configurato un indirizzo (vedi sotto).

Sul Mac salva, in `~/Library/Application Support/<identificatore dell'app>/`:

- `messages.json`: mittente, oggetto e stato dei messaggi recenti, per aprire subito la lista;
- `previews.json`: l'anteprima di quei messaggi;
- `drafts.json`: le risposte iniziate e non ancora inviate (ed eventuali
  `drafts-unreadable-….json`: copie di un file di bozze che MailBar non è riuscito a leggere,
  tenute da parte per non perdere nulla; le Impostazioni lo segnalano);
- `.first-launch`: la data di inizio della prova.

In `~/Library/Caches/<identificatore dell'app>/MessageView` stanno le regole di blocco della
vista dei messaggi formattati, già pronte per l'uso: non contengono nulla della posta.

I file con la posta sono leggibili solo dall'utente. Messaggi e anteprime si cancellano da
*Impostazioni › Informazioni › Cancella i messaggi e le anteprime salvati*, le bozze (copie
illeggibili comprese) da *Elimina le bozze…* lì accanto. Le preferenze, i VIP e i promemoria
stanno nelle preferenze dell'app.

**Messaggi formattati.** Il contenuto di un messaggio HTML è scritto da sconosciuti, quindi
MailBar lo mostra in una vista isolata: nessuno script del messaggio viene eseguito, nessun
collegamento a internet parte senza il tuo consenso, i link si aprono nel browser solo quando
li clicchi. Con le immagini remote attive vengono scaricate solo immagini, solo via https,
senza cookie e senza dire da quale messaggio. Prima di mostrare il primo messaggio la vista
controlla su sé stessa che queste protezioni siano davvero attive: se non lo sono non mostra
nulla, e il messaggio si legge come testo semplice. I messaggi che Mail considera
indesiderati sono sempre mostrati come testo semplice.

**Link e citazioni.** Passando il puntatore su un link, MailBar mostra dove porta davvero.
Se il testo di un link nomina un sito e il link ne apre un altro (anche quando l'indirizzo
sta in mezzo ad altre parole, nel testo che prende il posto di un'immagine non caricata, in
parole che il foglio di stile del messaggio disegna come virgolette, contatori o punti di un
elenco, è spezzato da spazi o disegnato lettera per lettera, compare sullo schermo in un
ordine diverso da quello in cui è scritto o usa punti e lettere che somigliano ad altri),
prima di aprirlo MailBar te lo dice e chiede conferma; lo stesso fa quando non riesce a
leggere che cosa mostra il link, per esempio se la scrittura è rovesciata a forza. Un link
che non mostra parole sue (un campione di colore, un banner) si legge dalle parole che un
lettore vede disegnate sopra di esso, se ce ne sono: testo, segni di un elenco, campi di un
modulo, il testo che prende il posto di un'immagine, ombre proiettate, riflessi. Le parole attaccate a un
indirizzo senza spazio, come si scrive in cinese, giapponese, coreano e thai, e le particelle
ebraiche col trattino («ב-») non sono prese per parte del sito. Un nome di file
(IMG_1234.HEIC, budget.numbers) non conta come sito. Il controllo non può leggere un indirizzo
mostrato come immagine, né parole che un'altra parte del messaggio disegna sopra un link che
ha già parole sue, o accanto a esso.
Quando rispondi a un messaggio formattato, la citazione contiene ciò che si leggeva sullo
schermo: il testo nascosto nei modi più comuni (dimensione zero o quasi, colore uguale allo
sfondo anche attraverso un filtro o una sfumatura, trasparente anche se la sua ombra cade
lontano, ritagliato, mascherato, oltre il bordo del riquadro che lo contiene, spostato fuori
pagina) viene lasciato fuori. Non esiste un modo per riconoscerli tutti (un riquadro dipinto
sopra le parole, per esempio, non viene visto): prima di inviare puoi leggere la citazione con
**Mostra**, accanto a «Includi il messaggio originale».

**Mittenti di fiducia.** Il caricamento automatico delle immagini per un mittente di fiducia
vale solo se il tuo fornitore di posta conferma che il messaggio viene davvero da quel
mittente. MailBar non crede a ciò che il messaggio dice di sé: legge soltanto il verdetto che
il fornitore scrive in cima al messaggio quando lo riceve (DMARC; dove il fornitore riporta
solo le firme, una firma DKIM valida del dominio del mittente), e gli crede solo se sta dove
sta di solito per quell'account (lo impara dai messaggi che apri: ne servono almeno otto).
Sulla posta vera è stato provato con iCloud, che scrive il verdetto su più righe, e con un
fornitore che riporta solo le firme; con gli altri (Gmail, Outlook, Yahoo…) il meccanismo è
lo stesso, ma va provato sui tuoi account (vedi *Prima di distribuire le build*). Quando la conferma
manca, le immagini si caricano con un clic. È un aiuto, non una garanzia: un fornitore che su
certi messaggi non scrive alcun verdetto, e non toglie quello scritto dal mittente, non si
può distinguere dal mittente.

**Risposte.** Il testo di una risposta passa a Mail attraverso una cartella temporanea privata
che viene cancellata subito dopo. Nei log finiscono solo conteggi e tempi. La notifica che
avvisa di una risposta non partita non nomina nessuno e non riporta il testo.

## Limiti da conoscere

- Mostra la **casella di entrata** e i messaggi **recenti**; per le altre caselle e per la
  posta vecchia c'è Mail.
- Gli **allegati** sono elencati e si aprono da Mail. I messaggi **crittografati** sono
  mostrati come testo, quelli molto grandi (oltre 4 MB) anche (e nelle risposte non vengono
  citati).
- **Mail deve essere aperto.** Chiuso Mail, MailBar lo dice e propone di aprirlo.
- Le risposte scritte in MailBar sono in testo semplice (vedi *Rispondere da MailBar*);
  inoltri e nuovi messaggi si scrivono nella finestra di Mail.
- MailBar non verifica le firme digitali (S/MIME, PGP): le segnala e rimanda a Mail.
- Con caselle molto grandi (decine di migliaia di messaggi) il controllo della posta nuova può
  richiedere qualche secondo, e le anteprime compaiono un po' alla volta.
- Archivia funziona se l'account ha una casella Archivio riconoscibile (Archive, Archivio,
  «Tutti i messaggi» di Gmail…); altrimenti MailBar lo segnala.

---

## Per chi sviluppa

Servono Xcode (o i Command Line Tools) e nient'altro: nessuna dipendenza esterna.

```bash
./build.sh
```

Compila `MailBar.app` per questo Mac. Con `UNIVERSAL=1 ./build.sh` la compila per Apple
silicon e Intel insieme.

```bash
./test.sh
```

Esegue i test automatici: lettura dei dati di Mail, lettura dei messaggi (MIME), vista HTML e
le sue protezioni, risposte e bozze, gesti, codici di verifica, promemoria, traduzioni
complete, regole degli script. Usano solo posta finta e non parlano mai con Mail:
nei test il collegamento con Mail è sigillato.

```bash
Tools/ui-test.sh
```

Prova l'interfaccia vera: l'app si apre con posta finta, fa clic, preme tasti, scrive e
«invia» una risposta (che non va da nessuna parte), apre un messaggio formattato nella vista
vera, tira la lista (anche cambiando idea a metà), scorre una riga e torna alla lista da un
messaggio con gesti del trackpad simulati, e riferisce quasi cinquanta controlli. Per circa
mezzo minuto compaiono una seconda icona di MailBar e le sue finestre. Il resoconto e
un'immagine di ogni schermata restano in `.build/ui-test/`. Va lanciato con lo schermo acceso
e senza usare il Mac mentre gira: a schermo bloccato macOS non completa animazioni e
scorrimenti e non consegna le scorciatoie dei pulsanti, e i controlli che li aspettano
vengono saltati (e segnalati); se nel frattempo un'altra app prende la tastiera o un clic
chiude il pannello, falliscono i controlli dei tasti e dei gesti. Finché il test gira il Mac
non spegne lo schermo; se lo schermo viene bloccato a metà, o se qualcuno usa il Mac, il
resoconto lo dice.

```bash
Tools/read-check.sh run --messages 40
```

Controllo **in sola lettura** sulla posta vera: chiede a Mail gli ultimi messaggi di ogni
account, li legge con lo stesso codice dell'app e stampa **soltanto numeri**: quanti ne ha
letti, quanti hanno HTML, immagini o allegati, quanto tempo ci vuole, a quanti mittenti il
fornitore dà conferma. Non stampa mai mittenti, oggetti o testo, e non invia, sposta, segna o
apre nulla. Non fa parte dell'app.

```bash
Tools/live-reply-test.sh accounts
```

Prova **dal vivo** dell'invio, su posta vera: non fa parte dell'app e non parte mai da sola.
`accounts` si limita a elencare gli account di Mail (solo numeri). Con
`run --account N --yes-send-two-emails-to-myself` manda un messaggio di prova dall'account
scelto a sé stesso, gli risponde passando per lo stesso percorso di invio di MailBar e
riferisce com'è arrivata la risposta (destinatari, oggetto, citazione, accenti: la struttura,
non il contenuto). **Invia due email vere**, quindi va lanciato solo quando lo decidi tu.
Con `--marker mbtest-…` (il marcatore è nel resoconto) risponde al messaggio di prova di una
prova precedente e manda soltanto la risposta.

```bash
open -n MailBar.app --args -MailBarDemo list
```

Modalità dimostrativa: tutta l'app con posta finta, utile per schermate e video senza mostrare
la tua posta. Al posto di `list`: `detail`, `search`, `snoozed`, `empty`, `permission`,
`notrunning`, `onboarding`, `html`, `compose`, `confirm`, `sending`, `notsent`, `drafts`,
`undo`, `pull`, `swipe`, `settings-general`, `settings-messages`, `settings-notifications`,
`settings-people`, `settings-about`.

### Com'è fatto il progetto

| Cartella | Contenuto |
|---|---|
| `Sources/App` | Avvio, icona nella barra dei menu, modello dell'app, risposte e annullamento, gesti, notifiche, scorciatoia, dati dimostrativi, auto-test |
| `Sources/Core` | Dialogo con Mail, lettura dei messaggi (MIME, HTML), archivio dei messaggi, bozze, anteprime, promemoria, VIP, preferenze, controllo degli aggiornamenti |
| `Sources/UI` | Le schermate (SwiftUI) |
| `Scripts` | Gli script AppleScript con cui MailBar parla con Mail |
| `Resources` | Icona e traduzioni (`it.lproj/Localizable.strings`) |
| `Tests` | I test automatici |
| `Tools` | Generatore dell'icona, test dell'interfaccia, controllo in sola lettura sulla posta vera, prova dal vivo dell'invio |
| `Screenshots` | Le schermate dell'app in italiano, con posta finta |
| `Config/product.conf` | Versione, identificatore, link, firma: tutto ciò che cambia quando pubblichi una versione |

Cinque regole che il codice rispetta e che conviene non rompere (i test le controllano):

1. Gli script restano **file di testo** eseguiti da `osascript`. Quelli compilati (`.scpt`)
   vengono riscritti dal sistema a ogni esecuzione e rompono la firma dell'app.
2. A Mail non si chiedono mai messaggi «per posizione» né con filtri `whose`: su caselle
   grandi bloccano Mail per minuti. Si chiedono per identificativo.
3. Lo script che invia (`Scripts/reply.applescript`) segue un ordine preciso, spiegato nel
   suo commento iniziale: annota ogni passo in un registro prima di farlo, controlla
   destinatari e mittente dentro Mail prima di inviare, e considera inviata una risposta solo
   quando Mail la toglie da quelle in uscita o segna come «risposto» il messaggio originale.
   Non chiude, non elimina e non nasconde mai nulla in Mail.
4. Test, auto-test e modalità dimostrativa non toccano né Mail (il collegamento è sigillato)
   né le impostazioni vere: le tengono in memoria (`MemoryDefaults`), così non lasciano file
   nella cartella Preferenze di chi li esegue.
5. Negli script nessuna variabile si chiama come una parola di AppleScript o di Mail
   (`kind`, `junk`, `source`, `sender`…): uno script così si compila senza errori e fallisce
   solo quando gira davvero.

Per aggiungere una lingua: copia `Resources/it.lproj` (per esempio in `de.lproj`), traduci la
parte destra di ogni riga e aggiungi la lingua a `CFBundleLocalizations` in `Info.plist`.

Per vedere cosa sta facendo l'app (nei log finiscono solo conteggi e tempi, mai mittenti,
oggetti o testo dei messaggi):

```bash
log show --last 10m --predicate 'subsystem == "local.mailbar.app"' --style compact
```

---

## Pubblicarla su GitHub

Il progetto è pronto per un repository: `.gitignore` esclude ciò che si rigenera (`.build/`,
`dist/`, `MailBar.app`) e nel progetto non ci sono chiavi né password da proteggere.

1. **Crea il repository** su <https://github.com/new>: un nome (per esempio `MailBar`),
   pubblico o privato, **senza** file iniziali (niente README, `.gitignore` o licenza: ci
   sono già, o si aggiungono dopo).
2. **Carica il progetto.** Nel Terminale, dalla cartella del progetto (`TUONOME` è il tuo
   nome utente su GitHub):

   ```bash
   git init -b main
   git add .
   git commit -m "MailBar 1.3.0"
   git remote add origin https://github.com/TUONOME/MailBar.git
   git push -u origin main
   ```

   Al primo `git push` serve l'accesso a GitHub: il modo più semplice è lo strumento `gh`
   (`brew install gh`, poi `gh auth login` una volta sola). I commit portano il nome e l'email
   impostati in git: se non vuoi rendere pubblica la tua email, prima del commit usa
   l'indirizzo privato che GitHub ti dà in *Settings › Emails*
   (`git config user.email "…@users.noreply.github.com"`).
3. **Pubblica la versione da scaricare.** `./package.sh` crea `dist/MailBar-1.3.0.dmg` e
   `dist/MailBar-1.3.0.zip`. Sul repository: *Releases › Draft a new release*, tag `v1.3.0`,
   le novità da `CHANGELOG.md`, e allega i due file.
4. **Scegli una licenza per il codice.** Senza un file `LICENSE` il codice si può leggere ma
   non riusare. Se vuoi che altri possano usarlo e modificarlo: sul repository *Add file ›
   Create new file*, nome `LICENSE`, poi *Choose a license template* (MIT è la più semplice).

Ogni nuova versione: alza `VERSION` e `BUILD` in `Config/product.conf`, aggiorna
`CHANGELOG.md`, lancia `./package.sh` e crea una nuova release con i file di `dist/`.

### Prima di distribuire le build

1. **Prova lettura e invio sui tuoi account.** La lettura si controlla senza rischi con
   `Tools/read-check.sh` (vedi *Per chi sviluppa*), che legge soltanto e riferisce numeri:
   lancialo su ogni tipo di account che vuoi dichiarare supportato (iCloud, Gmail,
   Exchange…) e guarda che tutti i messaggi vengano letti e quanti mittenti il fornitore
   conferma. Per l'invio, `Tools/live-reply-test.sh` manda due email di prova a te stesso e
   riferisce com'è arrivata la risposta. Il 18 dicembre 2026 è passato su un account vero:
   risposta partita dal percorso di MailBar, confermata in circa 2 secondi, arrivata con
   mittente, destinatario, «Re:», filo e accenti giusti, e con il testo segnato come
   citazione da Mail (vedi *Rispondere da MailBar*). Gli altri tipi di account restano da
   provare.
2. **Scegli l'identificatore** in `Config/product.conf` (`BUNDLE_ID`), con un nome tuo, per
   esempio `io.github.tuonome.mailbar`. Fallo una volta sola e prima di distribuire: macOS
   lega a quel nome il permesso su Mail e le impostazioni.
3. **Firma e notarizzazione (facoltative).** Senza, chi scarica il DMG deve sbloccarlo una
   volta (vedi *Per iniziare*) e macOS chiede di nuovo il permesso su Mail a ogni versione.
   Per evitarlo serve l'Apple Developer Program (a pagamento, annuale) con un certificato
   *Developer ID Application*: mettine il nome in `SIGN_IDENTITY`, crea una volta il profilo
   per la notarizzazione e mettilo in `NOTARY_PROFILE`:

   ```bash
   xcrun notarytool store-credentials mailbar-notary --apple-id TUO_APPLE_ID --team-id TUO_TEAM_ID
   ```

   Da quel momento `./package.sh` produce un DMG firmato e notarizzato, che si apre su
   qualsiasi Mac senza avvisi.
4. **Sito e assistenza.** In `WEBSITE_URL` metti l'indirizzo del repository e, se vuoi, in
   `SUPPORT_EMAIL` un indirizzo per l'assistenza: nell'app compaiono i pulsanti «Sito web» e
   «Contatta l'assistenza». Lasciati vuoti, restano nascosti.
5. **Il nome.** Esiste già, o è esistita, un'altra app per Mac chiamata «MailBar», con la
   stessa idea (le notizie pubbliche che si trovano sono del 2014–2015). Per un progetto
   gratuito conta meno; se vuoi un nome tuo, basta sostituire «MailBar» nei testi, in
   `Info.plist`, negli script di build e nelle traduzioni.

**Mac App Store.** Non è la strada più semplice per questa app: lo Store impone la sandbox,
e dentro la sandbox leggere i messaggi di Mail richiede un'eccezione che Apple concede di
rado, oltre a riscrivere il modo in cui MailBar parla con Mail. Il progetto è pensato per la
distribuzione diretta, con un DMG.

### Aggiornamenti

MailBar non si aggiorna da sola: avvisa che c'è una versione nuova e porta al download. Con
le release di GitHub:

1. In `Config/product.conf`, con il tuo nome utente al posto di `TUONOME`:

   ```bash
   UPDATE_FEED_URL="https://github.com/TUONOME/MailBar/releases/latest/download/update.json"
   DOWNLOAD_URL="https://github.com/TUONOME/MailBar/releases/latest"
   ```

2. `./package.sh` scrive anche `dist/update.json`: allegalo a ogni release, insieme al DMG.

L'indirizzo `releases/latest/download/…` porta sempre al file dell'ultima release: le copie
compilate con quell'indirizzo trovano da sole la versione nuova, in *Impostazioni ›
Informazioni › Cerca aggiornamenti*. Le copie compilate prima non lo conoscono.

---

## Se qualcosa non va

- **«Serve il tuo permesso».** *Impostazioni di Sistema › Privacy e sicurezza › Automazione*,
  attiva Mail sotto MailBar. Per far ripetere la domanda da capo:

  ```bash
  tccutil reset AppleEvents local.mailbar.app
  ```

- **Il permesso viene richiesto di nuovo dopo ogni build.** Succede con le build non firmate
  con un Developer ID: per macOS ogni build è un'app diversa. Con la firma vera il permesso
  resta.
- **La scorciatoia non funziona.** Un'altra app la usa già: MailBar lo segnala in
  *Impostazioni › Generali*; scegline un'altra.
- **Le notifiche arrivano doppie.** Le manda anche Mail: disattiva le sue in *Impostazioni di
  Sistema › Notifiche › Mail*.
- **Per segnalare un problema:** apri una *issue* sul repository e allega la diagnostica
  (*Impostazioni › Informazioni › Copia la diagnostica*): versione, stato e tempi dell'ultimo
  aggiornamento, senza nulla della posta.
