import argparse
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont


ROOT = Path(__file__).resolve().parents[1] / 'screenshots'
SIZE = (1440, 1000)
ACCENT = '#79f4d2'
INK = '#f3fbff'
MUTED = '#a4bfce'
SCENES = (
    ('library', '图库 / LIBRARY', (
        ('library-deep-sea', '照片，按日展开', '时间线 · 按日期找回每一次出发', 2900),
        ('grid', '一屏，多看几张', '平铺视图 · 更适合快速浏览整批照片', 2700),
        ('viewer', '点开，看到细节', '大图预览 · 双击缩略图打开照片', 3000),
    )),
    ('search', '查找 / SEARCH', (
        ('grid', '从整个相册开始', '在顶部搜索框输入你记得的文件名', 2600),
        ('search', '输入「山野」，缩小范围', '文件名筛选 · 只保留匹配的照片', 3100),
        ('viewer', '找到后，打开大图', '双击命中的缩略图即可预览', 2800),
    )),
    ('tasks', '任务 / TASK CONTROL', (
        ('task-running', '进度，一眼看见', '扫描进行中 · 已处理数量和控制按钮都在任务中心', 2800),
        ('task-paused', '有事，先暂停', '暂停后保留任务进度，界面显示「继续」', 3100),
        ('task-resumed', '空下来，再继续', '恢复扫描 · 从已完成的进度往下处理', 3000),
    )),
    ('themes', '外观 / APPEARANCE', (
        ('library-deep-sea', '深海模式', '暗色界面 · 隐去干扰，专注照片', 3000),
        ('library-daylight', '白天模式', '明亮界面 · 点击侧栏按钮即可切换', 3000),
    )),
    ('mobile', '手机 / MOBILE', (
        ('mobile-dark', '周末的照片，\n在手机上慢慢翻', '深海主题 · 按天浏览手机相册', 3200),
        ('mobile-light', '换个主题，\n接着看照片', '白天主题 · 点左上角的小鱼切换', 3200),
    )),
)


def backdrop():
    image = Image.new('RGB', SIZE)
    draw = ImageDraw.Draw(image)
    for level in range(24):
        top = level * SIZE[1] // 24
        bottom = (level + 1) * SIZE[1] // 24 - 1
        draw.rectangle((0, top, SIZE[0], bottom), fill=(7, 33 - level // 2, 46 - level))
    return image


def screenshot(image, name, xy, dimensions, radius):
    with Image.open(ROOT / f'caiyu-{name}.png') as source:
        shot = source.convert('RGB')
    if shot.size != dimensions:
        shot = shot.resize(dimensions, Image.Resampling.LANCZOS)
    left, top = xy
    right, bottom = left + dimensions[0] - 1, top + dimensions[1] - 1
    mask = Image.new('L', dimensions)
    ImageDraw.Draw(mask).rounded_rectangle((0, 0, right - left, bottom - top), radius, fill=255)
    draw = ImageDraw.Draw(image)
    draw.rounded_rectangle((left - 7, top + 8, right + 7, bottom + 12), radius + 7, fill='#050f1a')
    draw.rounded_rectangle((left - 2, top - 2, right + 2, bottom + 2), radius + 2, fill='#476779')
    image.paste(shot, xy, mask)


def render(background, fonts, category, number, index, steps, mobile):
    image = background.copy()
    draw = ImageDraw.Draw(image)
    name, title, caption, _ = steps[index]
    draw.rounded_rectangle((94, 37, 103, 53), 4, fill=ACCENT)
    draw.text((119, 46), '菜鱼照片小助手  /  CAIYU PHOTO INDEX', INK, fonts[21], anchor='lm')
    draw.text((1345, 46), f'{number:02d}  /  {category}', ACCENT, fonts[21], anchor='rm')
    if mobile:
        screenshot(image, name, (842, 116), (365, 790), 31)
        draw.multiline_text((94, 347), title, INK, fonts[59], spacing=18)
        draw.text((95, 552), caption, MUTED, fonts[25], anchor='lm')
    else:
        draw.text((94, 107), title, INK, fonts[37], anchor='lm')
        draw.text((1345, 109), caption, MUTED, fonts[21], anchor='rm')
        screenshot(image, name, (95, 141), (1250, 800), 16)
    draw.text((94, 969), '真实应用界面  /  SAMPLE DATA', MUTED, fonts[17], anchor='lm')
    draw.text((1345, 969), f'{index + 1:02d} / {len(steps):02d}', INK, fonts[17], anchor='rm')
    for step in range(len(steps)):
        start = 579 + step * 282 // len(steps)
        end = 579 + (step + 1) * 282 // len(steps) - 7
        draw.rounded_rectangle((start, 967, end, 972), 3, fill=ACCENT if step < index else '#355164')
    return image


def export(folder, background, fonts, number, slug, category, steps):
    frames, durations = [], []
    for index, (_, _, _, duration) in enumerate(steps):
        image = render(background, fonts, category, number, index, steps, slug == 'mobile')
        if index == 0:
            image.save(folder / f'{slug}.webp', quality=92, method=6)
        palette = image.quantize(colors=256, method=Image.Quantize.MEDIANCUT)
        base = image.quantize(palette=palette, dither=Image.Dither.FLOYDSTEINBERG)
        accent = base.getpixel((98, 45))
        start = 579 + index * 282 // len(steps)
        width = 579 + (index + 1) * 282 // len(steps) - 7 - start
        for progress in range(1, 9):
            frame = base.copy()
            ImageDraw.Draw(frame).rounded_rectangle((start, 967, start + width * progress // 8, 972), 3, fill=accent)
            frames.append(frame)
            durations.append(duration * progress // 80 * 10 - duration * (progress - 1) // 80 * 10)
    frames[0].save(folder / f'{slug}.gif', save_all=True, append_images=frames[1:],
                   duration=durations, loop=0, disposal=1, optimize=True)


def main():
    parser = argparse.ArgumentParser(description='Compose HD GIFs from real Flutter screenshots.')
    parser.add_argument('--font', default='/System/Library/Fonts/Hiragino Sans GB.ttc')
    args = parser.parse_args()
    fonts = {size: ImageFont.truetype(args.font, size, index=1 if size >= 37 else 0)
             for size in (17, 21, 25, 37, 59)}
    folder = ROOT / 'promo'
    folder.mkdir(exist_ok=True)
    background = backdrop()
    for number, (slug, category, steps) in enumerate(SCENES, start=1):
        export(folder, background, fonts, number, slug, category, steps)


if __name__ == '__main__':
    main()
