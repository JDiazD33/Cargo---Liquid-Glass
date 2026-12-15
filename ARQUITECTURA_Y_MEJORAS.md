# Liquid Glass & Acoustic Wave Studio — Arquitectura y Hoja de Ruta

## 1. Resumen del proyecto y hardware objetivo
* **Hardware objetivo:** MacBook Air M1 (2020) con 8 GB de RAM unificada.
* **Stack elegido:** Python 3 + `numpy` + `pillow` (sin dependencias pesadas de PyTorch/Diffusers).
* **Por qué se eligió este stack:**
  1. **Consumo de disco mínimo (~48 MB):** Un entorno virtual con `numpy` y `pillow` ocupa menos de 50 MB, frente a ~1.6 GB del toolchain completo de Rust o ~15-20 GB de modelos generativos locales.
  2. **Memoria según la ruta de render:** La prueba de CPU a 1200 × 1200 ocupó unos 75 MiB. Metal reutiliza los buffers durante el video. La resolución y la profundidad de campo determinan el tamaño de los buffers auxiliares.
  3. **Dos rutas de cálculo en Apple Silicon:** La ruta de CPU usa NumPy ARM64, enlazado con Accelerate para BLAS/LAPACK. La ruta opcional de GPU usa Metal mediante un puente nativo compatible con el entorno de Python 3.9.

## 2. Qué hace actualmente `liquid_glass_studio.py`
1. **Parser de prompts y análisis acústico (`parse_prompt`, `analyze_wav`):**
   * Traduce descripciones en lenguaje natural (`--prompt`) o espectros FFT reales de un archivo `.wav` (`--audio`) a parámetros físicos: frecuencia dominante en Hz, amplitud, relación de armónicos y paleta de iluminación.
2. **Signed Distance Field (SDF) 2D (`compute_logo_sdf`):**
   * Convierte cualquier logotipo PNG/JPG (mediante canal alfa o luminancia) en un campo de distancia euclidiana exacto ($O(N)$ separable de Felzenszwalb & Huttenlocher) para calcular bordes suaves sin escalonamiento.
   * `--logo-relief` toma el contorno del canal alfa de un PNG transparente y usa su luminancia como altura adicional. Así las dos comillas de Connection conservan sus pliegues al pasar de papel a vidrio.
3. **Simulación de superficie física (`render_liquid_glass`):**
   * **Ondas acústicas (cimática / modos de Faraday):** Superposición de ondas radiales amortiguadas por viscosidad, modos estacionarios angulares y difracción acústica alrededor del contorno del logotipo.
   * **Menisco capilar y vidrio tallado:** Simula la curvatura donde el aceite mineral trepa por tensión superficial alrededor de la pieza y el bisel convexo del bloque de vidrio.
4. **Óptica física en espacio de pantalla:**
   * Cálculo de normales y cáusticas mediante el Laplaciano negativo ($-\nabla^2 h$).
   * **Ley de Snell con dispersión cromática RGB real:** Índices de refracción diferenciados por canal ($n_R \approx 1.464$, $n_G = 1.472$, $n_B \approx 1.484$) muestreados sobre un entorno HDR procedural de estudio oscuro.
   * Reflexión especular de Fresnel, viñeta óptica, micro-grano de sensor y *tone mapping* ACES Filmic.

## 3. Mejoras implementadas

1. **Animación con audio, MP4 y ProRes.** `--animate` toma una ventana Hann centrada en el tiempo de cada fotograma, estima el espectro y suaviza la evolución de los parámetros. Los fotogramas RGB se envían por tubería al codificador a la tasa de `--fps`, que vale 60 por defecto. La duración sigue el audio salvo que se indique `--duration`. La entrada acepta WAV PCM o MP3. La fase visual se escala para evitar aliasing temporal al representar el portador acústico.
   `--motion fluid` realza las ondas con un ritmo más lento, desplaza la luz del estudio y añade un balanceo y acercamiento graduales de cámara.
2. **Cálculo en Metal.** `--backend metal` usa los kernels de `liquid_glass.m` para construir la altura, calcular la óptica RGB y aplicar profundidad de campo cuando está activada. El puente `liquid_glass_metal.m` reutiliza la geometría, los buffers y las canalizaciones a lo largo del video. Python controla la escena y la exportación. El tiempo de GPU mide los kernels. El tiempo de exportación incluye simulación, copia del fotograma y codificación.
3. **Ecuación de onda 2D.** `--wave-model pde` integra $h_{tt}=c^2\nabla^2h-\gamma h_t+F_{\mathrm{audio}}$ con diferencias finitas. El integrador divide cada fotograma en subpasos para mantener la estabilidad. Las interfaces aceite–vidrio tienen flujo nulo y el borde de la cubeta absorbe parte de la energía. `--wave-grid` controla la malla de simulación independientemente de la resolución del render.
4. **Óptica de doble capa y profundidad de campo.** `--optics layered` sigue la refracción en aire–vidrio y vidrio–aceite, con índices RGB, pérdidas en la segunda interfaz y absorción a lo largo del trayecto. `--glass-thickness` ajusta el grosor en cm dentro de una escena de 20 cm de ancho. `--dof` controla el tamaño de la apertura circular con un muestreo en luz lineal. Su radio crece al alejarse del contorno enfocado.

## 4. Ejecución

La CLI conserva los valores `--backend cpu`, `--wave-model analytic`, `--optics single` y `--dof 0` para el render original. Las opciones nuevas se pueden combinar.

```bash
./.venv/bin/python liquid_glass_studio.py \
  --logo logos-liquid-glass/cargo-liquid-glass-v3-mask.png \
  --palette cobalt --backend metal --wave-model pde \
  --optics layered --glass-thickness 2 --dof 0.66 \
  --resolution 1200 --output cargo.png

./.venv/bin/python liquid_glass_studio.py \
  --animate --motion fluid --audio pista.wav --fps 60 --duration 4 \
  --logo logos-liquid-glass/cargo-liquid-glass-v3-mask.png \
  --palette cobalt --backend metal --wave-model pde \
  --optics layered --dof 0.66 --resolution 720 --output cargo.mp4
```

Usa `--codec prores --output cargo.mov` para exportar ProRes 422. La CLI usa FFmpeg cuando está instalado. En macOS también puede decodificar MP3 con `afconvert` y exportar con AVFoundation mediante `liquid_glass_video.m`. Los puentes nativos se compilan con las herramientas de línea de comandos de Xcode. Metal y AVFoundation requieren acceso a sus servicios de macOS al ejecutar la CLI.

Los emblemas de Mac Device y Connection tienen sus mapas en `logos-liquid-glass`. Para repetir su apariencia, usa `--logo-relief --palette amethyst --glass-thickness 2.25` con `mac-device-v4-mask.png` y `--logo-relief --palette amber --glass-thickness 1.7` con `connection-v4-mask.png`.
