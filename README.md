# Cargo

Cargo convierte audio en ondas de luz sobre un logo de vidrio. La app para macOS usa SwiftUI, Metal, Accelerate y AVFoundation. La música y las imágenes se procesan en tu Mac.

<p align="center">
  <img src="docs/Cargo.png" alt="La C de Cargo en vidrio azul con ondas de luz alrededor del contorno" width="460">
</p>

## Compilar desde el repositorio

En un Mac con Xcode, abre `Cargo.xcodeproj`, selecciona el esquema **Cargo** y pulsa ⌘R. Para crear una aplicación independiente en la carpeta del proyecto, ejecuta estos comandos en Terminal.

```bash
git clone https://github.com/JDiazD33/Cargo---Liquid-Glass.git
cd Cargo---Liquid-Glass
./build.sh
open Cargo.app
```

## Abrir la app

Abre **Cargo.app** con doble clic. La compilación local incluye el icono, los cuatro logos y la pista **Resonancia**. Puedes mover la aplicación a Aplicaciones. Requiere macOS 14 o posterior y una GPU compatible con Metal. La aplicación funciona sin Python, FFmpeg ni Xcode.

1. Pulsa la barra espaciadora para escuchar la demo. Arrastra el cursor sobre la onda de audio para ver un instante concreto.
2. Usa **Audio → Cambiar** para abrir tu pista. También puedes arrastrar a la ventana un archivo de audio o una imagen. Prueba WAV, MP3 o M4A sin protección.
3. En **Logo**, selecciona Cargo, Connection, Mac Device o Nota. El botón **+** abre tu imagen. Un PNG con fondo transparente da la silueta más precisa. En imágenes opacas se estima el fondo a partir de los bordes.
4. En **Luz**, elige una paleta o usa el selector de color. En **Ondas**, cambia la intensidad, la velocidad de propagación y la amortiguación. Con intensidad cero puedes inspeccionar el vidrio en reposo.
5. Elige tamaño y fps en la barra superior. **Exportar** guarda la pista completa con el logo en MP4 H.264 o MOV ProRes 422. La opción PNG guarda el instante seleccionado.

Los controles se aplican a toda la pieza. Los ajustes de la sesión se pierden al cerrar la ventana. La salida es cuadrada.

### Probar Prisma

En **Logo**, cambia **Vidrio** por **Prisma** y pulsa la barra espaciadora. La luz blanca del logo se estira hacia dos esquinas del cristal y se separa en colores. La energía de las cuatro bandas controla la extensión de los destellos. La paleta modifica los reflejos del borde. Prueba **Cargo** con intensidad del 100 % y **Nota** al 58 %.

| Cargo · 100 % | Nota · 58 % |
| :---: | :---: |
| <img src="docs/Cargo-Prisma.png" alt="La C de Cargo se estira hacia los reflejos del cristal" width="320"> | <img src="docs/Nota-Prisma.png" alt="Una nota musical blanca con destellos de color en dos esquinas" width="320"> |
| [Ver Cargo con audio](docs/Cargo-Prisma.mp4) | [Ver Nota con audio](docs/Nota-Prisma.mp4) |

## Generar ejemplos

La pista **Resonancia** dura seis segundos. Después de compilar la app, puedes reproducir estos ejemplos con las máscaras incluidas. Los videos quedan en la carpeta local `Ejemplos`.

```bash
mkdir -p Ejemplos
./Cargo.app/Contents/MacOS/Cargo render Ejemplos/Cargo.mp4 --size 1080 --fps 60
./Cargo.app/Contents/MacOS/Cargo render Ejemplos/Cargo-Prisma.mp4 --finish Prisma --size 1440 --fps 60
./Cargo.app/Contents/MacOS/Cargo render Ejemplos/Nota-Prisma.mp4 --finish Prisma --logo logos-liquid-glass/nota-mask.png --intensity 0.58 --size 1440 --fps 60
./Cargo.app/Contents/MacOS/Cargo render Ejemplos/Connection.mp4 --palette Ámbar --logo logos-liquid-glass/connection-v4-mask.png --size 960 --intensity 0.78
./Cargo.app/Contents/MacOS/Cargo render Ejemplos/Mac-Device.mp4 --palette Iris --logo logos-liquid-glass/mac-device-v4-mask.png --size 960 --intensity 0.64
```

## Editar en Xcode

Abre **Cargo.xcodeproj**, selecciona el esquema **Cargo** y el destino **My Mac**. Pulsa ⌘R para ejecutar o ⌘U para probar. El proyecto tiene un destino de aplicación y otro de XCTest. La firma «Sign to Run Locally» sirve para desarrollo en el Mac. Para compartir una versión notarizada hay que configurarla con una identidad de distribución.

Para reconstruir la copia de la carpeta del proyecto, cierra la app y ejecuta `./build.sh`. El script usa la configuración Release del mismo proyecto de Xcode. El archivo Metal se empaqueta como recurso y se compila con el dispositivo en tiempo de ejecución.

| Archivo | Responsabilidad |
| --- | --- |
| Cargo/Editor.swift y Studio.swift | Interfaz, importación, transporte y exportación |
| Cargo/Signal.swift | Ventanas Hann, FFT, envolventes y ataques a 120 muestras de control por segundo |
| Cargo/Emblem.swift | Silueta y campo de distancia firmado |
| Cargo/Surface.metal y Renderer.swift | Ondas, refracción, iluminación y entrega del fotograma |
| Cargo/Export.swift y liquid_glass_video.m | Exportación de imágenes y escritura de video con audio |
| CargoTests/CargoTests.swift | Silencio, frecuencias, logos, búsqueda, intensidad, color y archivos de salida |

El movimiento es una interpretación visual de la señal. El motor mide cuatro bandas entre 24 Hz y 16 kHz, con límites en 160, 720 y 3200 Hz. En cada banda, la energía determina la fuerza y el tono dominante modula una oscilación ralentizada. Cada punto de la superficie consulta la señal con un retraso que depende de su distancia al contorno y de la velocidad elegida. Esta aproximación permite saltar por la canción y reproducir el mismo patrón en la vista previa y en la exportación. La cámara permanece fija.

## Línea de comandos

El ejecutable incluido en la app también acepta órdenes desde la carpeta del proyecto.

```bash
./Cargo.app/Contents/MacOS/Cargo render demo.mp4 --size 1080 --fps 60
./Cargo.app/Contents/MacOS/Cargo render foto.png --time 0.72 --palette Cereza
./Cargo.app/Contents/MacOS/Cargo render prueba.mov --audio pista.wav --logo logo.png
./Cargo.app/Contents/MacOS/Cargo --help
```

La herramienta anterior en Python se conserva para los renders por CPU, el modelo PDE, los mapas de relieve y las opciones originales. Consulta [la arquitectura de esa versión](ARQUITECTURA_Y_MEJORAS.md). El script opcional `Pruebas/componer.py` regenera la pista de demostración con NumPy.
