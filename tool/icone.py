"""Gera o ícone do app (variante B) em todos os tamanhos.

Uso: python3 tool/icone.py [pasta_previa]

Escreve:
- assets/icon/icone.svg, icone_foreground.svg e icone.png (1024 px, Linux/bandeja)
- android/app/src/main/res/mipmap-*/ic_launcher.png e ic_launcher_foreground.png
- windows/runner/resources/app_icon.ico (16 a 256 px)

`PESCOCO_FIM` é onde o pescoço termina e `DESCER` empurra a figura toda para
baixo, para a cabeça continuar centralizada com o pescoço mais curto.
Precisa de `cairosvg` e `Pillow` (pip install cairosvg pillow).
"""

import io
import sys
from pathlib import Path

import cairosvg
from PIL import Image

RAIZ = Path(__file__).resolve().parent.parent

# Antes (PR #2): pescoço até 940 e figura sem deslocamento.
PESCOCO_FIM = 820
DESCER = 60

FUNDO = "#22264B"


def figura(pescoco_fim: int, descer: int) -> str:
    """Cabeça, ciclos e tomate (coordenadas do desenho original de 1024 px)."""
    cabeca = (
        f'<path d="M330 {pescoco_fim} V800 C330 745 300 705 268 662 '
        "C222 600 196 530 196 452 C196 284 334 156 508 156 "
        "C672 156 794 268 812 424 L868 522 C880 543 872 563 850 571 "
        "L810 586 L804 694 C801 740 768 764 726 758 "
        f'L642 748 V{pescoco_fim} Z" fill="#FFB547"/>'
    )
    resto = (
        '<path d="M542.6 249.5 A205 205 0 0 1 692.6 379.9" stroke="#E8367A" stroke-width="30" fill="none" stroke-linecap="round"/>'
        '<polygon points="708.0,422.2 727.9,367.1 657.4,392.7" fill="#E8367A" stroke="#E8367A" stroke-width="9.0" stroke-linejoin="round"/>'
        '<path d="M700.5 492.6 A205 205 0 0 1 570.1 642.6" stroke="#43A047" stroke-width="30" fill="none" stroke-linecap="round"/>'
        '<polygon points="527.8,658.0 582.9,677.9 557.3,607.4" fill="#43A047" stroke="#43A047" stroke-width="9.0" stroke-linejoin="round"/>'
        '<path d="M457.4 650.5 A205 205 0 0 1 307.4 520.1" stroke="#1E88E5" stroke-width="30" fill="none" stroke-linecap="round"/>'
        '<polygon points="292.0,477.8 272.1,532.9 342.6,507.3" fill="#1E88E5" stroke="#1E88E5" stroke-width="9.0" stroke-linejoin="round"/>'
        '<path d="M299.5 407.4 A205 205 0 0 1 429.9 257.4" stroke="#7E57C2" stroke-width="30" fill="none" stroke-linecap="round"/>'
        '<polygon points="472.2,242.0 417.1,222.1 442.7,292.6" fill="#7E57C2" stroke="#7E57C2" stroke-width="9.0" stroke-linejoin="round"/>'
        '<ellipse cx="500" cy="460" rx="129.6" ry="120" fill="#E5483B"/>'
        '<polygon points="500.0,314.3 512.3,340.1 559.9,338.7 520.0,353.2 537.0,378.1 500.0,361.4 463.0,378.1 480.0,353.2 440.1,338.7 487.7,340.1" fill="#4CAF50" stroke="#4CAF50" stroke-width="7.2" stroke-linejoin="round"/>'
        '<path d="M500 349.6 Q504 313.6 521.6 304.0" stroke="#4CAF50" stroke-width="15.6" fill="none" stroke-linecap="round"/>'
    )
    return f'<g transform="translate(0 {descer})">{cabeca}{resto}</g>'


def svg_icone(pescoco_fim: int = PESCOCO_FIM, descer: int = DESCER) -> str:
    return (
        '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024" width="1024" height="1024">'
        f'<rect width="1024" height="1024" rx="230" fill="{FUNDO}"/>'
        f"{figura(pescoco_fim, descer)}</svg>"
    )


def svg_foreground(pescoco_fim: int = PESCOCO_FIM, descer: int = DESCER) -> str:
    # Ícone adaptativo do Android: figura em 60% para caber na área segura,
    # centralizada pelo meio da altura (topo 156 + descer até o fim do pescoço).
    meio_y = (156 + pescoco_fim) / 2 + descer
    return (
        '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024" width="1024" height="1024">'
        f'<g transform="translate(512 512) scale(0.6) translate(-532 {-meio_y:g})">'
        f"{figura(pescoco_fim, descer)}</g></svg>"
    )


def png(svg: str, tamanho: int) -> Image.Image:
    dados = cairosvg.svg2png(
        bytestring=svg.encode(), output_width=tamanho, output_height=tamanho
    )
    return Image.open(io.BytesIO(dados)).convert("RGBA")


def main() -> None:
    icone = svg_icone()
    frente = svg_foreground()

    pasta = RAIZ / "assets" / "icon"
    (pasta / "icone.svg").write_text(icone)
    (pasta / "icone_foreground.svg").write_text(frente)
    png(icone, 1024).save(pasta / "icone.png", optimize=True)

    res = RAIZ / "android" / "app" / "src" / "main" / "res"
    for nome, base in {"mdpi": 48, "hdpi": 72, "xhdpi": 96, "xxhdpi": 144, "xxxhdpi": 192}.items():
        png(icone, base).save(res / f"mipmap-{nome}" / "ic_launcher.png", optimize=True)
        png(frente, base * 108 // 48).save(
            res / f"mipmap-{nome}" / "ic_launcher_foreground.png", optimize=True
        )

    grande = png(icone, 256)
    grande.save(
        RAIZ / "windows" / "runner" / "resources" / "app_icon.ico",
        sizes=[(s, s) for s in (16, 24, 32, 48, 64, 128, 256)],
    )

    if len(sys.argv) > 1:
        previa(Path(sys.argv[1]))


def previa(destino: Path) -> None:
    """Antes e depois lado a lado, em tamanho grande e de tela inicial."""
    from PIL import ImageDraw

    destino.mkdir(parents=True, exist_ok=True)
    opcoes = [
        ("Antes", 940, 0),
        ("Meio-termo", 860, 40),
        ("Novo (escolhido)", PESCOCO_FIM, DESCER),
    ]
    larg = 420
    folha = Image.new("RGB", (larg * len(opcoes), 640), "#0D1320")
    risco = ImageDraw.Draw(folha)
    for i, (titulo, fim, desce) in enumerate(opcoes):
        x = i * larg
        folha.paste(png(svg_icone(fim, desce), 360), (x + 30, 50), png(svg_icone(fim, desce), 360))
        for j, t in enumerate((96, 48)):
            p = png(svg_icone(fim, desce), t)
            folha.paste(p, (x + 60 + j * 130, 460 + (96 - t) // 2), p)
        # Android adaptativo (máscara redonda).
        f = png(svg_foreground(fim, desce), 96)
        circ = Image.new("RGBA", (96, 96), (0, 0, 0, 0))
        ImageDraw.Draw(circ).ellipse((0, 0, 95, 95), fill=FUNDO)
        circ.alpha_composite(f.resize((144, 144)).crop((24, 24, 120, 120)))
        mascara = Image.new("L", (96, 96), 0)
        ImageDraw.Draw(mascara).ellipse((0, 0, 95, 95), fill=255)
        folha.paste(circ, (x + 260, 460), mascara)
        risco.text((x + 30, 16), titulo, fill="#DCE3F0", font_size=26)
    folha.save(destino / "pescoco_antes_depois.png")


if __name__ == "__main__":
    main()
