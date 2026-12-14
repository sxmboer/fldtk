// macOS backend check: widgets. Shows a few widgets, runs the event loop,
// then saves the window's pixels (read from its view bitmap) to
// build/check_widgets.png and prints the metrics of font 0 at size 14, the
// screens and the window's geometry.
//
// Build and run from the fldtk folder, after `dub build` (see
// docs/MACOS_PORT.md's "Checks"):
//   mkdir -p build
//   ldc2 -Isource docs/macos-checks/widgets.d libfldtk.a -L-framework -LCocoa \
//       -L-framework -LCoreText -L-framework -LOpenGL -L-lz -of=build/check_widgets && build/check_widgets
import fl;
import fl.png_image : writePng;
import fl.draw : fl_font, width, height, descent;
import std.stdio;

void main()
{
    auto win = new Window(360, 220, "fldtk on macOS");
    auto btn = new Button(20, 20, 150, 40, "Button");
    btn.labelsize(18);
    auto input = new Input(90, 80, 250, 30, "Input:");
    input.value("Hello, Quartz! éàü");
    auto slider = new HorSlider(20, 130, 320, 25);
    slider.value(0.4);
    auto check = new CheckButton(20, 170, 150, 30, "Check");
    check.value(1);
    new RoundButton(190, 170, 150, 30, "Round");
    win.end();
    win.show();

    foreach (i; 0 .. 30) fl.core.wait(0.05);

    fl_font(0, 14);
    writefln("font 0/14: height %s descent %s width('Hello') %.1f", height(), descent(), width("Hello", 5));
    int sx, sy, sw, sh;
    screenXYWH(sx, sy, sw, sh, 0);
    writefln("screens %s, screen 0: %s %s %s %s; window at %s,%s %sx%s", screenCount(), sx, sy, sw, sh,
        win.x(), win.y(), win.w(), win.h());

    auto img = captureWindow(win, 0, 0, win.w(), win.h());
    if (img is null) writeln("capture failed");
    else writefln("capture %sx%s -> %s", img.dataW(), img.dataH(), writePng("build/check_widgets.png", img));
    win.hide();
}
