// Widgets bound to plain variables with fl.bind: no callback code keeps
// them in step.
// Build: rdmd buildsamples.d test bind_variables
//
// What to try:
// - Drag the slider: the value box and the text field follow, and the
//   terminal shows volume when you press Print.
// - Type a number in the Typed field and press Enter, or leave the
//   field: the slider moves then, not at every key, because the field's
//   when() is whenEnterKey | whenRelease. The Station field works the
//   same way, which Print shows.
// - Reset sets volume = 50 in code: all three widgets follow.
// - The Elapsed box counts up from a timer that only changes the
//   variable.
// - Muted and Station show the same for a bool and a string.
import fl;
import std.stdio : writefln;

// The program's own state: plain variables, as an existing program
// would have them, with no GUI code.
int volume = 40;
bool muted;
string station = "Radio 1";
double elapsed = 0;

void tick() { elapsed += 0.5; }

void main(string[] args)
{
    auto window = new DoubleWindow(340, 230, "Bound variables");

    auto slider = new HorSlider(90, 20, 230, 25, "Volume");
    slider.alignment(alignLeft);
    slider.bounds(0, 100);
    slider.bind(&volume);

    auto shown = new ValueOutput(90, 55, 60, 25, "Shown");
    shown.bind(&volume);

    auto typed = new IntInput(250, 55, 70, 25, "Typed");
    typed.when(whenEnterKey | whenRelease);
    typed.bind(&volume);

    auto mute = new CheckButton(90, 90, 100, 25, "Muted");
    mute.bind(&muted);

    auto name = new Input(90, 120, 230, 25, "Station");
    name.when(whenEnterKey | whenRelease);
    name.bind(&station);

    auto time = new ValueOutput(90, 150, 80, 25, "Elapsed");
    time.bind(&elapsed);

    auto reset = new Button(90, 190, 100, 25, "Reset");
    reset.callback((w) { volume = 50; });

    auto print = new Button(220, 190, 100, 25, "Print");
    print.callback((w) {
        writefln("volume=%s muted=%s station=%s elapsed=%s",
                 volume, muted, station, elapsed);
    });

    window.end();
    window.show(args);

    void delegate() timer;
    timer = () { tick(); fl.core.repeatTimeout(0.5, timer); };
    fl.core.addTimeout(0.5, timer);

    fl.run();
}
