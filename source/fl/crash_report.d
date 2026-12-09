/*
 * Makes a crash say where it happened. On Linux, two mistakes end a
 * program without a word, through a signal:
 *
 * - using a variable that holds no object, such as a widget that was never
 *   made: a segmentation fault (SIGSEGV);
 * - an integer division by zero: SIGFPE.
 *
 * This module turns both into an error message with a stack trace, naming
 * the source line when the program is built with debug information (as
 * dub's default debug build is).
 *
 * This module does nothing on Windows: `fl.platform_win32`'s crash
 * handler (`crashVectoredHandler()`) reports an access violation and an
 * integer division by zero there, in the same form.
 *
 * Other signals that end a program, SIGBUS (a memory-mapped file that
 * shrank), SIGILL and SIGABRT (a C library giving up, after printing its
 * own message), are left alone: plain D code doesn't cause them.
 *
 * fl.core imports this module, so every program that uses fldtk gets it.
 * It imports nothing from fldtk, which keeps its module constructor out
 * of the import cycles between fldtk's own modules.
 */
module fl.crash_report;

version (linux)
{
    import core.sys.posix.signal : FPE_INTDIV, SA_SIGINFO, sigaction, sigaction_t, sigemptyset,
        siginfo_t, SIGFPE;

    // Made beforehand: the signal handler can't allocate.
    private __gshared Error divisionByZero;
    private __gshared Error arithmeticError;

    // Throws the error from where the signal arrived, so its stack trace
    // goes through the line that divided.
    extern (C) private void handleArithmeticSignal(int, siginfo_t* info, void*) nothrow @nogc
    {
        // Not `throw cond ? a : b`: dmd releases without the fix for
        // dlang/dmd#24530 compile that wrong when `cond` compares with an
        // enum member such as FPE_INTDIV, and throw the wrong error
        // (DMD_ISSUES.md).
        if (info.si_code == FPE_INTDIV)
            throw divisionByZero;
        throw arithmeticError;
    }

    shared static this()
    {
        import etc.linux.memoryerror : registerMemoryAssertHandler;

        registerMemoryAssertHandler();

        divisionByZero = new Error("integer division by zero");
        arithmeticError = new Error("arithmetic error");
        sigaction_t action;
        action.sa_sigaction = &handleArithmeticSignal;
        action.sa_flags = SA_SIGINFO;
        sigemptyset(&action.sa_mask);
        sigaction(SIGFPE, &action, null);
    }
}
