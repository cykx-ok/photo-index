from pathlib import Path

from PIL import Image, ImageDraw, ImageFont


def main():
    folder = Path(__file__).resolve().parents[1] / 'screenshots'
    steps = [
        ('library-deep-sea', '按天浏览旅行相册'),
        ('grid', '切换平铺，快速扫一眼'),
        ('search', '输入「山野」，按文件名筛选'),
        ('viewer', '双击照片，放大欣赏'),
        ('library-daylight', '换成白天主题'),
    ]
    font = ImageFont.truetype('/System/Library/Fonts/Hiragino Sans GB.ttc', 18)
    frames = []
    for index, (name, caption) in enumerate(steps):
        with Image.open(folder / f'caiyu-{name}.png') as source:
            image = source.convert('RGB').resize((900, 576), Image.Resampling.LANCZOS)
        frame = Image.new('RGB', (900, 626), '#091e32')
        frame.paste(image, (0, 50))
        draw = ImageDraw.Draw(frame)
        draw.text((20, 24), '菜鱼照片小助手', '#72e4d3', font, anchor='lm')
        draw.text((450, 24), caption, '#ffffff', font, anchor='mm')
        for position in range(len(steps)):
            left = 778 + position * 21
            color = '#ffbc72' if position == index else '#456378'
            draw.rounded_rectangle((left, 22, left + 14, 27), 3, fill=color)
        frames.append(frame.quantize(256, method=Image.Quantize.MEDIANCUT))
    frames[0].save(folder / 'demo.gif', save_all=True, append_images=frames[1:],
                   duration=[2400, 1800, 2500, 2200, 2400], loop=0, disposal=1)


if __name__ == '__main__':
    main()
