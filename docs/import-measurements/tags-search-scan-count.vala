class Item : Object { public int id; public Item(int id) { this.id = id; } }
int64 calls = 0;

// n items; "removed" ones chosen by pattern; removed one at a time by remove(item) in the given order;
// count the equal_func calls (the comparisons of the scan from the start)
void run(string name, int n, string pattern, bool descending) {
    TieredList<Item> list = new TieredList<Item>((a, b) => { calls++; return a == b; });
    Gee.ArrayList<Item> doomed = new Gee.ArrayList<Item>();
    for (int c = 0; c < n; c++) {
        Item it = new Item(c);
        list.add(it);
        bool gone = false;
        if (pattern == "scattered") gone = ((uint64) c * 2654435761UL) % 100 < 73;
        else if (pattern == "tail") gone = c >= (int) (n * 0.27);   // the last 73%
        if (gone) doomed.add(it);
    }
    int m = doomed.size, k = n - m;
    calls = 0;
    if (descending) { for (int i = m - 1; i >= 0; i--) list.remove(doomed[i]); }
    else { foreach (Item it in doomed) list.remove(it); }
    double mk = (double) m * k;
    print("%-34s n=%d m=%d k=%d  scanned=%lld   m*k=%.3g  m*k/2=%.3g  m*n/2=%.3g  m*(n+k)/2=%.3g  | scanned/(m*k)=%.3f\n",
        name, n, m, k, calls, mk, mk / 2, (double) m * n / 2, (double) m * (n + k) / 2, calls / mk);
}

void main() {
    int n = 20000;
    run("scattered, in list order", n, "scattered", false);
    run("scattered, reverse order", n, "scattered", true);
    run("all at the tail, in list order", n, "tail", false);
    run("all at the tail, reverse order", n, "tail", true);
}
