# Dynamic Notch

Prototipo macOS in SwiftUI e AppKit per il MacBook Pro con notch. Il pannello si espande sotto la tacca e ospita un timer focus da 25 minuti, l'apertura di Download, una demo di verifica Touch ID e una scansione facciale su richiesta.

La scansione usa Vision in locale per rilevare la presenza di un volto. La fotocamera si spegne al primo risultato o allo scadere della finestra di scansione. Le immagini non vengono salvate. L'azione Touch ID è una verifica interna all'app. Lo sblocco del Mac resta gestito da macOS.

## Avvio da sorgente

Con Xcode 26 selezionato e macOS compatibile con quella versione di Xcode:

```bash
./build.sh
open "dist/Dynamic Notch.app"
```

L'app compilata ha come requisito minimo macOS 14. Su macOS 26 i pulsanti usano Liquid Glass. Sulle versioni precedenti usano il materiale translucido di SwiftUI. Dalla barra dei menu si può nascondere la notch o uscire.

## Verifica sul MacBook Pro 16″ M1 Pro

Controllare l'allineamento della notch con e senza display esterno, il permesso e lo spegnimento della webcam, il prompt Touch ID, la fine del timer e il comportamento con Riduci movimento. Misurare CPU e memoria in Monitoraggio Attività a riposo e durante la scansione. Usare Instruments per osservare la fluidità durante apertura e chiusura. Il prototipo non include benchmark misurati.
