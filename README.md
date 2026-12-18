# Cargo

Cargo convierte audio en ondas de luz sobre un logo. Puedes iluminarlo como vidrio o prisma, sumergirlo bajo el agua o rodearlo de llamas. La app para macOS usa SwiftUI, Metal, Accelerate y AVFoundation. La música y las imágenes se procesan en tu Mac.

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

Abre **Cargo.app** con doble clic. Puedes moverla a Aplicaciones. Requiere macOS 14 o posterior y una GPU compatible con Metal. La aplicación funciona sin Python, FFmpeg ni Xcode.

1. En **Perfiles**, elige Apple Music, YouTube, Inmersión, Llamarada o Cargo. Pulsa la barra espaciadora para reproducir la escena. Arrastra el cursor sobre la onda de audio para ver un instante concreto. En cada perfil puedes editar el **Logo** o crear una **Intro**. **Guardar perfil** conserva tu versión en el Mac.
2. En **Audio → Generar música** elige un estilo, la duración de 1 a 180 segundos, el tempo de 50 a 190 BPM, la cantidad de notas y la percusión. **Generar audio** usa el número de variación que ves. **Otra variación** elige otro número y crea la pista. Repite el número y los ajustes para recuperar una composición. Cargo sintetiza instrumentos y ritmos localmente.
3. En **Audio → Cambiar** puedes abrir un WAV, MP3 o M4A sin protección, o recuperar la demo **Resonancia**. También puedes arrastrar audio o imágenes a la ventana.
4. En **Audio → Ajustar duración**, escribe el inicio y la duración en segundos y pulsa **Aplicar duración**. Si el tiempo supera el audio disponible, Cargo repite desde el inicio elegido. Puedes extender una pista hasta 600 segundos o mantener su duración original si es mayor. **Restaurar pista completa** recupera la fuente original. La onda, la reproducción y la exportación usan el mismo fragmento.
5. En **Diseño**, selecciona Cargo, Connection, Mac Device o Nota. **Crear logo** abre 21 íconos, un generador radial, texto de hasta ocho caracteres y un lienzo para dibujar. Pulsa **Usar logo** para aplicarlo. El botón **+** importa una imagen. Un PNG con fondo transparente da la silueta más precisa.
6. En **Acabado** elige una familia y una de sus cuatro variantes. Ajusta tamaño, rotación, brillo, dispersión y una de las 18 paletas o un color personalizado. **Combinar** prueba otro acabado, paleta y movimiento. La flecha junto al botón deshace la última combinación.
7. En **Ondas**, elige Natural, Anillos, Espiral, Marea, Cruce, Pétalos o Pulso. Ajusta intensidad, densidad, velocidad y amortiguación. Los cuatro controles de frecuencia afectan al movimiento y conservan el sonido original. Con intensidad cero puedes inspeccionar el vidrio en reposo.
8. Elige tamaño y fps en la barra superior. **Exportar** guarda el video en MP4 H.264 o MOV ProRes 422, el fotograma seleccionado en PNG o la pista activa en WAV. También puedes guardar un logo incluido o creado en Cargo como PNG transparente.

La salida es cuadrada. La resolución y los fps se eligen al exportar.

### Crear una intro

1. En **Perfiles**, elige una tarjeta y pulsa **Intro**. Por ejemplo, Apple Music empieza con la nota en prisma y termina con la manzana y «Music». YouTube usa un barrido de luz sobre el ícono de video.
2. En **Logo inicial**, crea un logo, abre una imagen o elige un emblema. **Diseño** y **Ondas** controlan cómo responde al sonido.
3. Escribe el **Nombre** de cierre de hasta 40 caracteres. En **Ícono final** puedes repetir el logo, elegir otro ícono o importar una segunda imagen. También puedes elegir **Solo nombre** o dejar el nombre vacío para mostrar solo el ícono.
4. **Canción** permite abrir audio, generar música, ajustar el fragmento o recuperar la pista del perfil. La intro dura lo mismo que la pista activa. Si repites un fragmento, el cierre aparece una vez al final del conjunto.
5. Elige **Ondas**, **Barrido** o **Destello**. Mueve **Inicio del cierre** entre el 25 % y el 75 % de la duración. Pulsa **Logo**, **Transición** o **Cierre** para inspeccionar cada etapa y **Ver intro** para reproducirla desde el principio.
6. **Exportar MP4** guarda la intro con audio. El menú superior **Exportar** también ofrece ProRes 422 y PNG del fotograma visible.

### Guardar y recuperar perfiles

Cada perfil conserva su edición mientras la ventana está abierta. **Guardar perfil** guarda una versión por perfil en `~/Library/Application Support/Cargo/Perfiles`. Incluye el diseño, las ondas, la intro, el modo elegido, los recortes y copias de las imágenes y pistas personalizadas. Puedes cerrar la aplicación y volver a elegir la tarjeta para recuperar tu versión.

La flecha circular junto a **Guardar perfil** recupera los valores iniciales. Para reemplazar la edición guardada por esos valores, pulsa **Guardar perfil** otra vez. Los cambios sin guardar se pierden al cerrar la ventana.

### Perfiles de referencia

**Original** reproduce la grabación con su pista, su animación y su ritmo. Cargo adapta el encuadre al lienzo cuadrado. Centra la nota de Apple Music y mantiene el ancho de la barra de YouTube. Puedes recortar y repetir tanto la imagen como el sonido en **Audio → Ajustar duración**.

**Logo** anima el ícono durante toda la pista con Metal. Si haces ajustes de diseño mientras ves el original, Cargo pasa a **Logo**. En **Intro**, los ajustes se aplican al logo animado y se mantiene el cierre. Si cambias la canción, puedes recuperar la opción **Original** con **Audio → Cambiar → Recuperar pista del perfil**.

Los clips y sus miniaturas de referencia se mantienen fuera de Git. Para una compilación con referencias locales, coloca los clips en `Cargo/Galeria/AppleMusic.mp4` y `Cargo/Galeria/YouTube.mp4` antes de compilar. Las miniaturas opcionales usan el mismo nombre con extensión PNG. Las referencias son [Apple Music de Optical Arts](https://opticalarts.studio/work/music) y [Buckle Up de Antfood](https://www.antfood.com/labs/crafting-youtubes-first-sonic-brand). Si falta un clip, su perfil sigue disponible en **Logo** e **Intro** con una composición de Cargo. Al abrir la app se selecciona Apple Music si está presente su video y, en caso contrario, Cargo.

### Acabados

| Familia | Variantes |
| --- | --- |
| Vidrio | Vidrio, Escarcha, Cromo, Neón |
| Prisma | Prisma, Órbita, Facetas, Aurora |
| Agua | Arrecife, Abismo, Burbujas, Remolino |
| Sol | Corona, Llamas, Magma, Estallido |

| Inmersión · Agua | Llamarada · Sol |
| :---: | :---: |
| <img src="Cargo/Galeria/Agua.png" alt="Gota luminosa bajo el agua" width="240"> | <img src="Cargo/Galeria/Sol.png" alt="Sol rodeado de llamas y chispas" width="240"> |

El movimiento de las corrientes y el fuego depende de la energía acumulada de la pista. Puedes saltar a cualquier instante y ver la misma escena en la vista previa y el archivo final.

### Probar Prisma

En **Diseño → Acabado**, cambia **Vidrio** por **Prisma** y pulsa la barra espaciadora. La luz blanca del logo se estira hacia dos esquinas del cristal y se separa en colores. La energía de las cuatro bandas controla la extensión de los destellos. La paleta modifica los reflejos del borde. Prueba **Cargo** con intensidad del 100 % y **Nota** al 58 %.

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
| Cargo/Inspector.swift | Controles de diseño, ondas, generación de música y duración |
| Cargo/Profiles.swift y ProfileStore.swift | Perfiles, guardado local y lectura de referencias |
| Cargo/Intro.swift | Secuencia, tiempos, ícono y tipografía del cierre |
| Cargo/Composition.swift | Síntesis estéreo, variaciones, recortes, repeticiones y WAV |
| Cargo/LogoDesign.swift y LogoWorkshop.swift | Íconos vectoriales, formas radiales, tipografía y dibujo |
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
./Cargo.app/Contents/MacOS/Cargo render nota.mp4 --profile "Apple Music"
./Cargo.app/Contents/MacOS/Cargo render intro.mp4 --profile YouTube --mode editable
./Cargo.app/Contents/MacOS/Cargo render agua.mp4 --profile Inmersión --finish Remolino
./Cargo.app/Contents/MacOS/Cargo render sol.mp4 --profile Llamarada --finish Corona
./Cargo.app/Contents/MacOS/Cargo render foto.png --time 0.72 --palette Cereza
./Cargo.app/Contents/MacOS/Cargo render prueba.mov --audio pista.wav --logo logo.png
./Cargo.app/Contents/MacOS/Cargo render musica.wav --compose Cristal --seed 374 --duration 8 --bpm 100
./Cargo.app/Contents/MacOS/Cargo render Aurora.mp4 --audio musica.wav --icon Molinete --palette Boreal --finish Aurora --pattern Espiral
./Cargo.app/Contents/MacOS/Cargo render Planeta.mp4 --compose Pulso --seed 912 --bpm 114 --duration 6 --icon Planeta --finish Órbita --palette Atardecer --pattern Anillos --intensity 0.64
./Cargo.app/Contents/MacOS/Cargo render iniciales.mp4 --audio pista.wav --start 2.5 --duration 12 --text JD --finish Facetas
./Cargo.app/Contents/MacOS/Cargo --help
```

El modo `--mode intro` usa los valores iniciales del perfil. Puedes sustituir el logo, el nombre, el ícono final, la transición y el audio por separado. Por ejemplo,

```bash
./Cargo.app/Contents/MacOS/Cargo render musica.mp4 --profile "Apple Music" --mode intro
./Cargo.app/Contents/MacOS/Cargo render canal.mp4 --profile YouTube --mode intro --name "Mi canal" --icon Play --end-icon Ritmo --sequence Barrido
./Cargo.app/Contents/MacOS/Cargo render mar.mov --profile Inmersión --mode intro --name "Marea" --end-logo firma.png --sequence Ondas --change 0.6 --audio mar.wav --duration 6
```

La herramienta anterior en Python se conserva para los renders por CPU, el modelo PDE, los mapas de relieve y las opciones originales. Consulta [la arquitectura de esa versión](ARQUITECTURA_Y_MEJORAS.md). El script opcional `Pruebas/componer.py` regenera la pista de demostración con NumPy.
