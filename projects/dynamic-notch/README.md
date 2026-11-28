# Dynamic Notch

Prototipo macOS in SwiftUI e AppKit per il MacBook Pro con notch. Il pannello si espande sotto la tacca al passaggio del puntatore e si richiude all’uscita e ospita un timer focus da 5, 15 o 25 minuti, accessi a Download, Documenti e Calcolatrice, verifica dell’identità tramite macOS e scansione facciale su richiesta.

La scansione usa Vision in locale per rilevare un singolo volto centrato per più fotogrammi consecutivi. La notch mostra un indicatore di scansione e il risultato nella stessa superficie. La fotocamera si spegne al primo risultato o allo scadere della finestra di scansione. Le immagini non vengono salvate. Il pulsante Verifica usa l’autenticazione di macOS con i metodi disponibili sul dispositivo. Al risveglio dallo standby, macOS gestisce lo sblocco tramite Touch ID, Apple Watch compatibile o password. La fotocamera parte solo quando si seleziona Volto nella sessione utente.

## Avvio da sorgente

Con Xcode 26 selezionato e macOS compatibile con quella versione di Xcode:

```bash
./build.sh
open "dist/Dynamic Notch.app"
```

L'app compilata ha come requisito minimo macOS 14. Il raccordo nero unisce la tacca a un pannello in vetro. Su macOS 26 pannello e controlli usano Liquid Glass nativo. Il pulsante con la puntina mantiene il pannello aperto mentre si usano le schede Azioni e Focus. In modalità compatta gli indicatori sono ai lati della fotocamera. Sulle versioni precedenti i controlli hanno uno sfondo traslucido. Dalla barra dei menu si può usare il display con tacca, selezionare quello principale, nascondere il pannello o uscire. Su un display senza tacca il pannello si apre sotto la barra dei menu.

## Verifica sul MacBook Pro 16″ M1 Pro

Controllare l'allineamento della notch con e senza display esterno, il permesso e lo spegnimento della webcam, il prompt Touch ID, la fine del timer e il comportamento con Riduci movimento. Misurare CPU e memoria in Monitoraggio Attività a riposo e durante la scansione. Usare Instruments per osservare la fluidità durante apertura e chiusura. Il prototipo non include benchmark misurati.

## Raccolta file

Trascina file dal Finder sulla notch per raccogliere collegamenti nella scheda File. Seleziona un nome per mostrarlo nel Finder. Il pulsante meno rimuove il collegamento dalla raccolta. I collegamenti durano fino alla chiusura dell’app.

Il Calendario mostra la settimana, consente di sfogliare le date e tornare a oggi. Crono permette di avviare, mettere in pausa e azzerare il conteggio anche dopo aver richiuso e riaperto la notch.

## Utility della preview

Il menu Utility contiene lo specchio locale, promemoria di pausa, conversioni, Musica e Sistema. La scheda Focus propone quattro intervalli di lavoro da 25 minuti con tre pause da 5. File condivide i collegamenti raccolti tramite il servizio AirDrop di macOS.

Il convertitore supporta immagini statiche leggibili da AppKit verso PDF, PDF con testo selezionabile o documenti RTF/TXT verso TXT UTF-8, e filmati compatibili con AVFoundation verso MP4. Musica e Spotify compaiono quando installati. Il testo del brano usa il campo lyrics di Musica quando disponibile. Sistema campiona la CPU quando la vista è aperta e mostra RAM installata e spazio libero sul volume utente.

Per creare un bundle Intel e Apple silicon eseguire `bash build.sh --universal` su un Mac con Xcode 26. Lo script verifica le due architetture con lipo. Il requisito minimo del bundle è macOS 14. La prova hardware su Intel e Apple silicon è da effettuare.

La vista Isola affianca lettore, timer, volume di uscita e del lettore selezionato, batteria e agenda. La freccia aggiorna i dati del brano; la copertina appare per i brani di Musica con immagine disponibile. Seleziona il calendario per autorizzare la lettura degli eventi.
