class Left00 { public int x = 0; }
class Right00 { public int y = 0; }
class Left01 { public int x = 1; }
class Right01 { public int y = 1; }
class Left02 { public int x = 2; }
class Right02 { public int y = 2; }
class Left03 { public int x = 3; }
class Right03 { public int y = 3; }
class Left04 { public int x = 4; }
class Right04 { public int y = 4; }
class Left05 { public int x = 5; }
class Right05 { public int y = 5; }
class Left06 { public int x = 6; }
class Right06 { public int y = 6; }
class Left07 { public int x = 7; }
class Right07 { public int y = 7; }
class Left08 { public int x = 8; }
class Right08 { public int y = 8; }
class Left09 { public int x = 9; }
class Right09 { public int y = 9; }
class Left10 { public int x = 10; }
class Right10 { public int y = 10; }
class Left11 { public int x = 11; }
class Right11 { public int y = 11; }
class Left12 { public int x = 12; }
class Right12 { public int y = 12; }
class Left13 { public int x = 13; }
class Right13 { public int y = 13; }
class Left14 { public int x = 14; }
class Right14 { public int y = 14; }
class Left15 { public int x = 15; }
class Right15 { public int y = 15; }
class Left16 { public int x = 16; }
class Right16 { public int y = 16; }
class Left17 { public int x = 17; }
class Right17 { public int y = 17; }
class Left18 { public int x = 18; }
class Right18 { public int y = 18; }
class Left19 { public int x = 19; }
class Right19 { public int y = 19; }
class Left20 { public int x = 20; }
class Right20 { public int y = 20; }
class Left21 { public int x = 21; }
class Right21 { public int y = 21; }
class Left22 { public int x = 22; }
class Right22 { public int y = 22; }
class Left23 { public int x = 23; }
class Right23 { public int y = 23; }
class Left24 { public int x = 24; }
class Right24 { public int y = 24; }
class Left25 { public int x = 25; }
class Right25 { public int y = 25; }
class Left26 { public int x = 26; }
class Right26 { public int y = 26; }
class Left27 { public int x = 27; }
class Right27 { public int y = 27; }
class Left28 { public int x = 28; }
class Right28 { public int y = 28; }
class Left29 { public int x = 29; }
class Right29 { public int y = 29; }

int main() {
    Mutex m = Mutex(); Cond c = Cond(); int ready = 0; bool go = false;
    Thread<int> t1 = new Thread<int>("a", () => {
        m.lock(); ready++; while (!go) c.wait(m); m.unlock();
        int s = 0;
        s += new Left00().x;
        s += new Left01().x;
        s += new Left02().x;
        s += new Left03().x;
        s += new Left04().x;
        s += new Left05().x;
        s += new Left06().x;
        s += new Left07().x;
        s += new Left08().x;
        s += new Left09().x;
        s += new Left10().x;
        s += new Left11().x;
        s += new Left12().x;
        s += new Left13().x;
        s += new Left14().x;
        s += new Left15().x;
        s += new Left16().x;
        s += new Left17().x;
        s += new Left18().x;
        s += new Left19().x;
        s += new Left20().x;
        s += new Left21().x;
        s += new Left22().x;
        s += new Left23().x;
        s += new Left24().x;
        s += new Left25().x;
        s += new Left26().x;
        s += new Left27().x;
        s += new Left28().x;
        s += new Left29().x;
        return s;
    });
    Thread<int> t2 = new Thread<int>("b", () => {
        m.lock(); ready++; while (!go) c.wait(m); m.unlock();
        int s = 0;
        s += new Right00().y;
        s += new Right01().y;
        s += new Right02().y;
        s += new Right03().y;
        s += new Right04().y;
        s += new Right05().y;
        s += new Right06().y;
        s += new Right07().y;
        s += new Right08().y;
        s += new Right09().y;
        s += new Right10().y;
        s += new Right11().y;
        s += new Right12().y;
        s += new Right13().y;
        s += new Right14().y;
        s += new Right15().y;
        s += new Right16().y;
        s += new Right17().y;
        s += new Right18().y;
        s += new Right19().y;
        s += new Right20().y;
        s += new Right21().y;
        s += new Right22().y;
        s += new Right23().y;
        s += new Right24().y;
        s += new Right25().y;
        s += new Right26().y;
        s += new Right27().y;
        s += new Right28().y;
        s += new Right29().y;
        return s;
    });
    while (true) { m.lock(); bool r = ready == 2; m.unlock(); if (r) break; Thread.yield(); }
    m.lock(); go = true; c.broadcast(); m.unlock();
    t1.join(); t2.join();
    return 0;
}
