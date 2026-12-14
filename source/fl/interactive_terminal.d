/*
 * A Terminal that runs a program: an fldtk addition, not an FLTK class.
 * `InteractiveTerminal.startInteractive()` starts a program attached to a
 * pseudo-terminal (`forkpty()`), shows what it writes (ANSI escape
 * sequences included, through `Terminal`) and sends it what the user
 * types, so that shells and terminal programs see a real terminal.
 *
 * The program's output is read when the pseudo-terminal has data
 * (`fl.core.addFd()`), and the program is stopped when its side of the
 * pseudo-terminal closes. Keys without text (arrows, Home, End, Delete)
 * are sent as VT100/xterm sequences. On macOS, Command shortcuts stay with
 * the terminal (Cmd+C copies, Cmd+A selects all, Cmd+V pastes into the
 * program) and Ctrl+C interrupts the program; elsewhere, where
 * `stateCommand` is Ctrl, every key goes to the program. Resizing the
 * widget resizes the pseudo-terminal (`TIOCSWINSZ`), which sends the
 * program `SIGWINCH`.
 *
 * POSIX only (Linux and macOS): on Windows `startInteractive()` throws,
 * ConPTY isn't used. On Linux `forkpty()` is in glibc 2.34 and later;
 * older systems need `-lutil`.
 *
 * Everything the child process needs (`argv`, the environment, the
 * paths to try for a program found through `PATH`) is built before
 * `fork()`: after it the child only makes system calls, never allocating
 * through the garbage collector, which another thread may have held.
 */
module fl.interactive_terminal;

import fl.terminal : Terminal;
import fl.enumerations : Event, stateCtrl, stateCommand;
static import fl.enumerations;
static import fl.core;

version (Posix)
{
    import core.stdc.errno : errno, EAGAIN, EINTR, ECHILD;
    import core.sys.posix.fcntl : fcntl, F_GETFL, F_SETFL, O_NONBLOCK, O_WRONLY, open;
    import core.sys.posix.signal : kill, SIGTERM, SIGKILL;
    import core.sys.posix.sys.types : pid_t;
    import core.sys.posix.sys.wait : waitpid, WNOHANG, WIFEXITED, WEXITSTATUS, WIFSIGNALED, WTERMSIG;
    import core.sys.posix.unistd : close, read, write, dup2, execve, _exit, STDERR_FILENO;

    private extern (C) nothrow @nogc
    {
        /// A pseudo-terminal's size (`struct winsize`).
        struct WinSize
        {
            ushort row, col, xpixel, ypixel;
        }

        /// `forkpty()` (`<util.h>` on macOS, `<pty.h>` on Linux).
        pid_t forkpty(int* amaster, char* name, const(void)* termp, const(WinSize)* winp);
        int ioctl(int fd, ulong request, ...);
        /// The environment of this process.
        extern __gshared const(char)** environ;
    }

    version (OSX) private enum ulong TIOCSWINSZ = 0x80087467;
    else version (linux) private enum ulong TIOCSWINSZ = 0x5414;
    else private enum ulong TIOCSWINSZ = 0; // not supported: the size isn't updated
}

/**
 * A `Terminal` showing a program running on a pseudo-terminal, and sending
 * it what the user types.
 *
 * Example:
 * ---
 * auto term = new InteractiveTerminal(0, 0, 640, 400);
 * win.end();
 * win.show();
 * term.startInteractive("/bin/zsh", ["-l"]);
 * ---
 */
class InteractiveTerminal : Terminal
{
    private int masterFd_ = -1;
    private int childPid_ = -1;
    private bool running_;
    private int exitStatus_ = -1;

    /// Called when the program has ended, with `exitStatus()`.
    void delegate(int status) onExit;

    this(int x, int y, int w, int h, string label = null)
    {
        super(x, y, w, h, label);
    }

    /// With the display's rows and columns and the history's rows given,
    /// as `Terminal`'s own constructor of the same shape.
    this(int x, int y, int w, int h, string label, int rows, int cols, int hist)
    {
        super(x, y, w, h, label, rows, cols, hist);
    }

    ~this()
    {
        import core.memory : GC;

        // stopInteractive() changes the event loop's file descriptor
        // list, which is only safe outside the collector's finalization
        if (!GC.inFinalizer()) stopInteractive();
    }

    /// Whether a program started by `startInteractive()` is running.
    bool running() const { return running_; }

    /// The ended program's exit code, or 128 + its signal if a signal
    /// ended it (143 or 137 after `stopInteractive()`); -1 while it runs.
    int exitStatus() const { return exitStatus_; }

    /**
     * Starts program `exePath` with `args`, attached to a pseudo-terminal
     * of this terminal's display size, and connects it to this widget.
     * A program already running is stopped first.
     *
     * A path without `/` is searched in `PATH` (the one in `env` if it has
     * one). `env`, when given, is the program's whole environment;
     * otherwise it inherits this process's. `discardStderr` sends the
     * program's standard error to `/dev/null`; by default it goes to the
     * terminal with the standard output, as in a terminal.
     *
     * Throws: an `Exception` if the pseudo-terminal can't be made, and on
     * Windows.
     */
    void startInteractive(string exePath, string[] args = [], string[string] env = null,
        bool discardStderr = false)
    {
        version (Posix)
        {
            import std.string : toStringz;
            import std.algorithm.searching : canFind;
            import std.array : split;

            stopInteractive();

            // -- what the child needs, built before fork() -----------------
            auto argv = new const(char)*[args.length + 2];
            argv[0] = exePath.toStringz;
            foreach (i, a; args) argv[i + 1] = a.toStringz;
            argv[$ - 1] = null;

            const(char)** envp = environ;
            string path;
            if (env !is null)
            {
                auto entries = new const(char)*[env.length + 1];
                size_t n;
                foreach (key, value; env) entries[n++] = (key ~ "=" ~ value).toStringz;
                entries[n] = null;
                envp = entries.ptr;
                path = env.get("PATH", null);
            }
            else
            {
                import std.process : environment;
                path = environment.get("PATH", null);
            }
            // the programs to try, as exec_with_env() does in ddn-fltk's shim
            const(char)*[] candidates;
            if (exePath.canFind('/'))
                candidates = [exePath.toStringz];
            else
            {
                if (!path.length) path = "/usr/local/bin:/usr/bin:/bin";
                foreach (dir; path.split(':'))
                    candidates ~= (dir.length ? dir ~ "/" ~ exePath : exePath).toStringz;
            }
            candidates ~= null;
            const(char)* devNull = "/dev/null".toStringz;

            WinSize size;
            size.row = cast(ushort)(displayRows() > 0 ? displayRows() : 24);
            size.col = cast(ushort)(displayColumns() > 0 ? displayColumns() : 80);

            // -- the child ----------------------------------------------------
            int fd = -1;
            pid_t pid = forkpty(&fd, null, null, &size);
            if (pid < 0)
            {
                import std.format : format;
                throw new Exception(format("Could not start %s: forkpty() failed (errno %s)", exePath, errno));
            }
            if (pid == 0)
            {
                if (discardStderr)
                {
                    int nullFd = open(devNull, O_WRONLY);
                    if (nullFd >= 0)
                    {
                        dup2(nullFd, STDERR_FILENO);
                        if (nullFd != STDERR_FILENO) close(nullFd);
                    }
                }
                for (auto c = candidates.ptr; *c !is null; c++)
                    execve(*c, argv.ptr, envp);
                _exit(127);
            }

            // -- the parent ---------------------------------------------------
            masterFd_ = fd;
            childPid_ = pid;
            running_ = true;
            exitStatus_ = -1;
            fcntl(masterFd_, F_SETFL, fcntl(masterFd_, F_GETFL) | O_NONBLOCK);
            fl.core.addFd(masterFd_, &readOutput);
        }
        else
            throw new Exception("InteractiveTerminal: programs can't be run in a terminal on this platform yet");
    }

    /// Stops the program (`SIGTERM`, then `SIGKILL` if it doesn't end at
    /// once) and closes its pseudo-terminal.
    void stopInteractive()
    {
        version (Posix)
        {
            // the program first: closing the pseudo-terminal would send it
            // SIGHUP before SIGTERM
            if (childPid_ > 0)
            {
                if (!reap(false))
                {
                    import core.thread : Thread;
                    import core.time : msecs;

                    kill(childPid_, SIGTERM);
                    // a moment to end on SIGTERM. A program that exits
                    // waits for its terminal output to be read, so read it.
                    bool ended;
                    foreach (_; 0 .. 10)
                    {
                        readPending();
                        if ((ended = reap(false)) == true) break;
                        Thread.sleep(5.msecs);
                    }
                    if (!ended)
                    {
                        kill(childPid_, SIGKILL);
                        closeMaster(); // drops its unread output, so it can exit
                        reap(true);
                    }
                }
                childPid_ = -1;
            }
            closeMaster();
        }
        running_ = false;
    }

    /// Sends `text` to the program, as if typed.
    void sendInput(const(char)[] text)
    {
        version (Posix)
        {
            if (!running_ || masterFd_ < 0) return;
            size_t offset = 0;
            while (offset < text.length)
            {
                auto written = write(masterFd_, text.ptr + offset, text.length - offset);
                if (written > 0) offset += written;
                else if (written < 0 && errno == EINTR) continue;
                else break; // the program doesn't read: drop the rest
            }
        }
    }

    version (Posix)
    {
        /// Waits for the program (at once, or until it ends if `block`);
        /// records its exit status. Returns whether it ended.
        private bool reap(bool block)
        {
            int status;
            while (true)
            {
                pid_t r = waitpid(childPid_, &status, block ? 0 : WNOHANG);
                if (r == childPid_)
                {
                    if (WIFEXITED(status)) exitStatus_ = WEXITSTATUS(status);
                    else if (WIFSIGNALED(status)) exitStatus_ = 128 + WTERMSIG(status);
                    return true;
                }
                if (r < 0 && errno == EINTR) continue;
                return r < 0 && errno == ECHILD; // gone already
            }
        }

        /// The program wrote: shows what is there. Its side of the
        /// pseudo-terminal closing (end of file, or `EIO`) means it ended.
        private void readOutput(int fd)
        {
            ubyte[4096] buffer;
            bool closed;
            while (true)
            {
                auto count = read(fd, buffer.ptr, buffer.length);
                if (count > 0)
                {
                    append(cast(const(char)[]) buffer[0 .. count]);
                    continue;
                }
                if (count < 0 && errno == EINTR) continue;
                if (count < 0 && errno == EAGAIN) break;
                closed = true; // 0 (end of file), or EIO once the program's side closed
                break;
            }
            if (closed || reap(false)) programEnded();
        }

        /// Shows the program's output that is ready, without waiting.
        private void readPending()
        {
            if (masterFd_ < 0) return;
            ubyte[4096] buffer;
            while (true)
            {
                auto count = read(masterFd_, buffer.ptr, buffer.length);
                if (count > 0) append(cast(const(char)[]) buffer[0 .. count]);
                else if (count < 0 && errno == EINTR) continue;
                else break;
            }
        }

        private void closeMaster()
        {
            if (masterFd_ >= 0)
            {
                fl.core.removeFd(masterFd_);
                close(masterFd_);
                masterFd_ = -1;
            }
        }

        private void programEnded()
        {
            closeMaster();
            if (childPid_ > 0)
            {
                reap(true);
                childPid_ = -1;
            }
            running_ = false;
            if (onExit !is null) onExit(exitStatus_);
        }

        /// Tells the program the display's size.
        private void updateWindowSize()
        {
            if (masterFd_ < 0 || TIOCSWINSZ == 0) return;
            WinSize size;
            size.row = cast(ushort) displayRows();
            size.col = cast(ushort) displayColumns();
            ioctl(masterFd_, TIOCSWINSZ, &size);
        }
    }

    override void resize(int X, int Y, int W, int H)
    {
        super.resize(X, Y, W, H);
        version (Posix) updateWindowSize();
    }

    /// The sequence a terminal sends for key `key` without text, or null.
    private static string keySequence(int key)
    {
        // fully qualified: FlGroup's end() and others shadow these names
        alias K = fl.enumerations;
        switch (key)
        {
            case K.up: return "\x1b[A";
            case K.down: return "\x1b[B";
            case K.right: return "\x1b[C";
            case K.left: return "\x1b[D";
            case K.home: return "\x1b[H";
            case K.end: return "\x1b[F";
            case K.deleteKey: return "\x1b[3~";
            default: return null;
        }
    }

    override int handle(Event e)
    {
        if (running_)
        {
            switch (e)
            {
                case Event.push:
                {
                    int handled = super.handle(e);
                    takeFocus();
                    return handled ? handled : 1;
                }
                case Event.keyDown:
                {
                    // macOS: Command shortcuts (copy, select all, paste) stay
                    // with the terminal; Ctrl is a separate key there
                    version (OSX)
                        if (fl.core.eventState(stateCommand) && !fl.core.eventState(stateCtrl))
                        {
                            if (fl.core.eventKey() == 'v')
                            {
                                fl.core.paste(this, 1);
                                return 1;
                            }
                            return super.handle(e);
                        }
                    string text = fl.core.eventText();
                    if (text.length) sendInput(text);
                    else if (auto seq = keySequence(fl.core.eventKey())) sendInput(seq);
                    return 1;
                }
                case Event.paste:
                    sendInput(fl.core.eventText());
                    return 1;
                default:
                    break;
            }
        }
        return super.handle(e);
    }
}
