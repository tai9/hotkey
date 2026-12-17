// What opens when HOTKEY.app does. A Rive script cannot write files, so this
// hands the game its last save and writes down each new one it prints.
//
// The process that macOS started becomes the game itself, which gives it the
// app's own name and icon in the Dock. A child stays behind to do the writing.
#import <AppKit/AppKit.h>
#include <copyfile.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <mach-o/dyld.h>
#include <pwd.h>
#include <removefile.h>
#include <signal.h>
#include <spawn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/file.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>
#include <util.h>

// Rive's own strip along the bottom of the window, which it adds to the size asked for.
enum { STATUS_BAR = 28 };

static const char MARK[] = "HOTKEY_SAVE ";
static const char VERSION[] = "H1|";
static const char END[] = "|end";

static void fail(const char *what) {
    fprintf(stderr, "HOTKEY: %s: %s\n", what, strerror(errno));
    exit(1);
}

static char *join(const char *a, const char *b) {
    char *path;
    if (asprintf(&path, "%s/%s", a, b) < 0) fail("out of memory");
    return path;
}

static void folder(const char *path) {
    if (mkdir(path, 0755) != 0 && errno != EEXIST) fail(path);
}

static int whole(const char *text) {
    size_t n = strlen(text), e = strlen(END);
    return strncmp(text, VERSION, strlen(VERSION)) == 0 && n > e && strcmp(text + n - e, END) == 0;
}

// The file's first line, or NULL when there is no file.
static char *first_line(const char *path) {
    FILE *f = fopen(path, "r");
    if (!f) return NULL;
    char *line = NULL;
    size_t room = 0;
    ssize_t n = getline(&line, &room, f);
    fclose(f);
    if (n < 0) return strdup("");
    line[strcspn(line, "\r\n")] = 0;
    return line;
}

static char *last_save(const char *save) {
    char *text = first_line(save);
    if (!text) return "new";
    if (whole(text)) return text;
    // Not ours to overwrite: put it aside and start afresh.
    char *aside;
    if (asprintf(&aside, "%s.unreadable-%ld", save, (long)time(NULL)) > 0) rename(save, aside);
    return "new";
}

// Swapped in whole, so quitting halfway never leaves half a save.
static void write_save(const char *save, const char *text) {
    char *fresh;
    if (asprintf(&fresh, "%s.tmp", save) < 0) return;
    FILE *f = fopen(fresh, "w");
    if (f) {
        int ok = fprintf(f, "%s\n", text) > 0;
        ok = fclose(f) == 0 && ok;
        if (ok) rename(fresh, save);
    }
    free(fresh);
}

// Drops the colour codes a terminal gets.
static void plain(char *line) {
    char *to = line;
    for (char *p = line; *p;) {
        if (p[0] == 27 && p[1] == '[') {
            p += 2;
            while (*p && !((*p >= 'A' && *p <= 'Z') || (*p >= 'a' && *p <= 'z'))) p++;
            if (*p) p++;
        } else {
            *to++ = *p++;
        }
    }
    while (to > line && (to[-1] == '\n' || to[-1] == '\r' || to[-1] == ' ')) to--;
    *to = 0;
}

// Until the game closes: saves go to the save, the rest to a log.
static void keep(int from, const char *save, const char *log_path, int echo) {
    FILE *in = fdopen(from, "r");
    FILE *log = fopen(log_path, "w");
    char *line = NULL, *written = NULL;
    size_t room = 0;
    while (in && getline(&line, &room, in) >= 0) {
        plain(line);
        char *mark = strstr(line, MARK);
        if (!mark) {
            if (log) fprintf(log, "%s\n", line), fflush(log);
            if (echo >= 0) dprintf(echo, "%s\n", line);
            continue;
        }
        // Printed bare, and again in the log after a time and a place.
        char *text = mark + strlen(MARK);
        if (!whole(text)) {
            if (log) fprintf(log, "a save came through cut short\n"), fflush(log);
        } else if (!written || strcmp(text, written) != 0) {
            write_save(save, text);
            free(written);
            written = strdup(text);
        }
    }
}

// Prints the size of the screen with the menu bar. Run as a process of its own: asking makes a process known to the window
// server, and this one has yet to become the game.
static int print_screen(void) {
    @autoreleasepool {
        NSScreen *screen = NSScreen.screens.firstObject;
        if (!screen) return 1;
        printf("%.0f %.0f\n", screen.frame.size.width, screen.frame.size.height);
    }
    return 0;
}

static int ask_screen(const char *self, int *width, int *height) {
    int fd[2];
    if (pipe(fd) != 0) return 0;
    posix_spawn_file_actions_t files;
    posix_spawn_file_actions_init(&files);
    posix_spawn_file_actions_adddup2(&files, fd[1], STDOUT_FILENO);
    posix_spawn_file_actions_addclose(&files, fd[0]);
    posix_spawn_file_actions_addclose(&files, fd[1]);
    char *args[] = {(char *)self, "--screen", NULL};
    char *none[] = {NULL};
    pid_t child;
    int started = posix_spawn(&child, self, &files, NULL, args, none) == 0;
    close(fd[1]);
    FILE *in = fdopen(fd[0], "r");
    int got = started && in && fscanf(in, "%d %d", width, height) == 2;
    if (in) fclose(in);
    if (started) waitpid(child, NULL, 0);
    return got && *width > 0 && *height > STATUS_BAR;
}

int main(int argc, char **argv) {
    if (argc == 2 && strcmp(argv[1], "--screen") == 0) return print_screen();
    char found[PATH_MAX], here[PATH_MAX];
    uint32_t size = sizeof found;
    if (_NSGetExecutablePath(found, &size) != 0 || !realpath(found, here)) fail("cannot find the app");
    char *self = strdup(here);
    *strrchr(here, '/') = 0;  // MacOS
    char *engine = join(here, "HOTKEY");
    *strrchr(here, '/') = 0;  // Contents
    char *resources = join(here, "Resources");

    // Every install has an id of its own, and its data goes by that. Delete the
    // app and install it again, and the game starts from nothing.
    char *id = first_line(join(resources, "install-id"));
    if (!id || !*id || strchr(id, '/')) fail("the app is incomplete");
    const char *home = getenv("HOME");
    if (!home || !*home) {
        struct passwd *user = getpwuid(getuid());
        home = user ? user->pw_dir : "/tmp";
    }
    char *data = join(home, "Library/Application Support/HOTKEY");
    folder(data);
    data = join(data, id);
    folder(data);

    // Held by the game and the writer alike. A second copy just leaves.
    int lock = open(join(data, ".lock"), O_CREAT | O_RDWR, 0644);
    if (lock < 0) fail("cannot write to Application Support");
    if (flock(lock, LOCK_EX | LOCK_NB) != 0) {
        fprintf(stderr, "HOTKEY is already open.\n");
        return 0;
    }

    // The engine writes beside the project it runs, so it gets a copy.
    char *run = join(data, "run");
    removefile(run, NULL, REMOVEFILE_RECURSIVE);
    if (copyfile(join(resources, "game"), run, NULL, COPYFILE_ALL | COPYFILE_RECURSIVE) != 0) fail("cannot unpack the game");

    char *save = join(data, "progress.txt");
    char *given;
    if (asprintf(&given, "--data=save=%s", last_save(save)) < 0) fail("out of memory");

    int testing = argc > 1 && strncmp(argv[1], "-psn", 4) != 0;
    // As large as the screen takes: Rive trims it to clear the menu bar and Dock.
    char *viewport = NULL;
    int width, height;
    if (!testing && ask_screen(self, &width, &height)) {
        if (asprintf(&viewport, "--viewport=%dx%d", width, height - STATUS_BAR) < 0) fail("out of memory");
    }

    // A terminal, not a pipe: a pipe would hold lines back until the end.
    int ours, theirs;
    if (openpty(&ours, &theirs, NULL, NULL, NULL) != 0) fail("openpty");
    pid_t writer = fork();
    if (writer < 0) fail("fork");
    if (writer == 0) {
        setsid();
        signal(SIGINT, SIG_IGN);
        signal(SIGTERM, SIG_IGN);
        close(theirs);
        keep(ours, save, join(data, "last-run.log"), testing ? STDOUT_FILENO : -1);
        _exit(0);
    }
    close(ours);

    char **args = calloc(argc + 4, sizeof *args);
    int n = 0;
    args[n++] = engine;
    args[n++] = run;
    args[n++] = given;
    if (viewport) args[n++] = viewport;
    // Extra arguments, with standard input, reach the engine: for tests.
    if (testing)
        for (int i = 1; i < argc; i++) args[n++] = argv[i];
    else
        dup2(theirs, STDIN_FILENO);
    dup2(theirs, STDOUT_FILENO);
    dup2(theirs, STDERR_FILENO);
    if (theirs > STDERR_FILENO) close(theirs);
    if (chdir(run) != 0) fail(run);
    execv(engine, args);
    fail("cannot start the engine");
}
