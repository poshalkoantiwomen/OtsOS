/*
  MIT License
  Copyright (C) 2026, poshalkoantiwomen
  */

#include <X11/Xlib.h>
#include <X11/extensions/shape.h>
#include <string.h>

#define margin 16

int main(void) {
    Display *dpy;
    Window root, win;
    XFontStruct *font;
    XSetWindowAttributes at;
    XEvent ev;
    GC gc, mgc;
    Pixmap mask;
    char *txt[] = {
        "Activate Linux",
        "Go to t.me/otsoslinux to activate Linux",
    };
    int i, n, fh, gap, tw, lw, w, h, sw, sh;

    dpy = XOpenDisplay(NULL);
    if (!dpy)
        return 1;

    font = XLoadQueryFont(dpy, "fixed");
    if (!font)
        return 1;

    n = sizeof(txt) / sizeof(txt[0]);
    fh = font->ascent + font->descent;
    gap = 4;
    tw = 0;
    for (i = 0; i < n; i++) {
        lw = XTextWidth(font, txt[i], strlen(txt[i]));
        if (lw > tw)
            tw = lw;
    }

    w = tw + margin * 2;
    h = fh * n + gap * (n - 1) + margin * 2;
    sw = DisplayWidth(dpy, DefaultScreen(dpy));
    sh = DisplayHeight(dpy, DefaultScreen(dpy));
    root = RootWindow(dpy, DefaultScreen(dpy));

    at.override_redirect = True;
    at.background_pixmap = None;
    at.event_mask = ExposureMask;
    win = XCreateWindow(dpy, root, sw - w - margin, sh - h - margin,
                        w, h, 0, CopyFromParent, InputOutput, CopyFromParent,
                        CWOverrideRedirect | CWBackPixmap | CWEventMask, &at);

    gc = XCreateGC(dpy, win, 0, NULL);
    XSetFont(dpy, gc, font->fid);
    XSetForeground(dpy, gc, 0xffffff);

    mask = XCreatePixmap(dpy, win, w, h, 1);
    mgc = XCreateGC(dpy, mask, 0, NULL);
    XSetFont(dpy, mgc, font->fid);
    XSetForeground(dpy, mgc, 0);
    XFillRectangle(dpy, mask, mgc, 0, 0, w, h);
    XSetForeground(dpy, mgc, 1);
    for (i = 0; i < n; i++)
        XDrawString(dpy, mask, mgc, margin,
                    margin + font->ascent + i * (fh + gap),
                    txt[i], strlen(txt[i]));

    XShapeCombineMask(dpy, win, ShapeBounding, 0, 0, mask, ShapeSet);
    // empty input region
    XShapeCombineMask(dpy, win, ShapeInput, 0, 0, None, ShapeSet);

    XMapWindow(dpy, win);

    for (;;) {
        XNextEvent(dpy, &ev);
        if (ev.type == Expose && ev.xexpose.count == 0) {
            for (i = 0; i < n; i++)
                XDrawString(dpy, win, gc, margin,
                            margin + font->ascent + i * (fh + gap),
                            txt[i], strlen(txt[i]));
            XRaiseWindow(dpy, win);
        }
    }
}
