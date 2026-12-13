/**
 * A timer: calls its callback every `interval` seconds while the program
 * runs.
 *
 * ---
 * auto tick = new Timer(1);    // starts at once: every second
 * tick.callback((o)
 * {
 *     seconds++;               // o is the timer itself
 *     if (seconds == 10) o.stop();
 * });
 * ---
 *
 * The interval decides whether it runs: more than 0 runs it, 0 stops it.
 * A timer made with an interval starts at once, and setting `interval`
 * on a running timer starts counting the new interval from that moment.
 * `stop()` stops it with its interval kept, and `start()` starts it
 * again.
 *
 * A timer is not a widget: it has no place in a window and draws
 * nothing. Fluid has it as a Timer node, which goes in a function or
 * among a window's widgets; its name becomes a variable, or a field of
 * the class, like a named widget's.
 *
 * The callback runs on the event loop, between events, like a widget's:
 * it may change widgets and variables bound with `fl.bind`, and the
 * screen shows the changes when it returns. A callback that takes longer
 * than the interval doesn't pile up calls: the next one waits until it
 * returns. Ticks come back at the same rhythm, without drifting, as long
 * as the program keeps up.
 *
 * A running timer stays alive, and keeps calling its callback, until it
 * is stopped, even when nothing in the program refers to it any more.
 *
 * Built on `fl.core.addTimeout()` and `fl.core.repeatTimeout()`.
 */
module fl.timer;

import fl.core : addTimeout, removeTimeout, repeatTimeout;

/// The code a `Timer` calls at every tick; it gets the timer itself.
alias TimerCallback = void delegate(Timer);

/// See this module's doc comment.
class Timer
{
    private double interval_ = 0;
    private bool running_;
    private TimerCallback callback_;

    /// Makes a timer that ticks every `interval` seconds, starting now;
    /// with 0 it waits for an interval to be set.
    this(double interval = 0)
    {
        this.interval(interval);
    }

    /// The time between two ticks, in seconds.
    double interval() const { return interval_; }

    /// Sets the time between two ticks, in seconds, and starts the timer:
    /// the first tick comes `seconds` from now. 0 (or less) stops it.
    void interval(double seconds)
    {
        stop();
        interval_ = seconds > 0 ? seconds : 0;
        start();
    }

    /// Starts the timer: the first tick comes one interval from now.
    /// Does nothing while it runs, or while its interval is 0.
    void start()
    {
        if (running_ || interval_ <= 0) return;
        running_ = true;
        addTimeout(interval_, &tick);
    }

    /// Stops the timer; its interval stays, for `start()`.
    void stop()
    {
        if (!running_) return;
        running_ = false;
        removeTimeout(&tick);
    }

    /// Whether the timer runs.
    bool running() const { return running_; }

    /// The code called at every tick.
    TimerCallback callback() { return callback_; }

    /// ditto
    void callback(TimerCallback cb) { callback_ = cb; }

    private void tick()
    {
        if (!running_) return;
        // The next tick is booked first, so a callback that stops the
        // timer or sets a new interval removes it again.
        repeatTimeout(interval_, &tick);
        if (callback_ !is null) callback_(this);
    }
}

unittest
{
    import fl.core : hasTimeout, resetForTest;
    resetForTest();
    scope (exit) resetForTest();

    // An interval starts it; 0 doesn't.
    auto idle = new Timer;
    assert(!idle.running && idle.interval == 0);
    idle.start();
    assert(!idle.running);

    auto t = new Timer(0.5);
    assert(t.running && t.interval == 0.5);
    assert(hasTimeout(&t.tick));

    // Ticks call the callback and book the next one.
    int calls;
    Timer seen;
    t.callback((o) { calls++; seen = o; });
    t.tick();
    assert(calls == 1 && seen is t && t.running && hasTimeout(&t.tick));

    // stop() keeps the interval; start() runs it again.
    t.stop();
    assert(!t.running && t.interval == 0.5 && !hasTimeout(&t.tick));
    t.start();
    assert(t.running && hasTimeout(&t.tick));

    // A callback can stop its own timer.
    t.callback((o) { o.stop(); });
    t.tick();
    assert(!t.running && !hasTimeout(&t.tick));

    // Setting an interval on a stopped timer starts it; 0 stops it.
    t.callback(null);
    t.interval = 2;
    assert(t.running && t.interval == 2);
    t.interval = 0;
    assert(!t.running && !hasTimeout(&t.tick));
}
