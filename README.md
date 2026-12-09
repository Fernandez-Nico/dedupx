#  dedupx

> Herramienta CLI rápida en Python para detectar archivos duplicados reales (mediante **SHA-256**), localizar los archivos más pesados y limpiarlos de forma segura.

![Estado](https://img.shields.io/badge/estado-en_desarrollo-yellow)
![Licencia](https://img.shields.io/badge/licencia-MIT-blue)

##  Características principales

- **Detección fiable por contenido (SHA-256):** No se fía solo del nombre; compara el hash real de los archivos.
- **Filtrado en 3 etapas para mayor velocidad:** Agrupa primero por tamaño, luego por hash parcial de los primeros 4 KB y por último calcula el SHA-256 completo por bloques (*chunks*).
- **Top archivos pesados (`--top`):** Muestra los archivos más grandes de una carpeta con formato legible (`KB`, `MB`, `GB`).
- **Seguridad ante todo:** Por defecto funciona en modo simulación (`--dry-run`) y permite mover duplicados a una carpeta de cuarentena (`--quarantine`) o eliminarlos (`--delete`) conservando siempre una copia original.

---

## Instalación

```bash
git clone https://github.com/Fernandez-Nico/dedupx.git
cd dedupx
python --version  # Requiere Python 3.10 o superior
```

---

##  Uso rápido

```powershell
# Analizar una carpeta y ver duplicados + top 5 archivos más pesados (sin borrar nada)
python main.py C:\Users\Admin\Downloads --top 5

# Mover archivos duplicados sobrantes a una carpeta de cuarentena
python main.py C:\Users\Admin\Downloads --quarantine C:\Users\Admin\Desktop\duplicados_cuarentena

# Eliminar archivos duplicados sobrantes de forma permanente (conserva 1 copia)
python main.py C:\Users\Admin\Downloads --delete
```

---

### Versión en Shell (Linux / Bash)

Si estás en **Linux** (o en WSL / Git Bash) y quieres ejecutar la versión en Bash sin depender de Python, usa `shell/dedupx.sh`:

```bash
# Dar permiso de ejecución una sola vez
chmod +x shell/dedupx.sh

# Analizar una carpeta y ver duplicados + top 5 archivos más pesados (modo simulación)
./shell/dedupx.sh /ruta/a/tu/carpeta --top 5

# Mover archivos duplicados sobrantes a una carpeta de cuarentena
./shell/dedupx.sh /ruta/a/tu/carpeta --quarantine ./duplicados_cuarentena

# Eliminar archivos duplicados sobrantes de forma permanente (conserva 1 copia)
./shell/dedupx.sh /ruta/a/tu/carpeta --delete
```

> **Requisitos en Linux:** `bash`, utilidades estándar (`find`, `sort`, `awk`, `tr`, `wc`) y `sha256sum` (o `shasum`).

## Roadmap

- [x] Escaneo de duplicados en 3 pasos (tamaño -> hash parcial -> SHA-256 completo)
- [x] Listado de archivos más pesados (`--top`)
- [x] Modo seguro por defecto, cuarentena (`--quarantine`) y borrado (`--delete`)
- [ ] Exportación de informe en JSON (`--report`)
- [ ] Ignorar rutas o extensiones personalizadas (`--exclude`)
- [ ] Tests unitarios automatizados

---

## 📄 Licencia

Este proyecto está bajo la Licencia MIT. Consulta el archivo [LICENSE](LICENSE) para más detalles.
