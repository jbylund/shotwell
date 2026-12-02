// Sorting 60,000 items that stand for the photos of a view. Every item has a unique 64-bit sort key (exposure
// second plus the rank of the filename within a second), so a comparator over the key is a total order, as
// DataSet's comparator wrapper makes it. Shapes: sorted, reversed, shuffled, and "sorted plus a few new items
// at the end" (what a bulk add of an import batch looks like).
use std::time::Instant;

struct Obj { key: u64, _pad: [u64; 6] }

struct Rng(u64);
impl Rng {
    fn next(&mut self) -> u64 { self.0 ^= self.0 << 13; self.0 ^= self.0 >> 7; self.0 ^= self.0 << 17; self.0 }
}

fn median(mut v: Vec<f64>) -> f64 { v.sort_by(|a, b| a.partial_cmp(b).unwrap()); v[v.len() / 2] }

fn time<F: FnMut()>(reps: usize, mut f: F) -> f64 {
    let mut v = Vec::new();
    for _ in 0..reps { let t = Instant::now(); f(); v.push(t.elapsed().as_secs_f64() * 1000.0); }
    median(v)
}

// LSD radix sort of (key, idx) pairs, 16 bits per pass, skipping passes where all digits are equal
fn radix(v: &mut Vec<(u64, u32)>, tmp: &mut Vec<(u64, u32)>) {
    for pass in 0..4 {
        let shift = pass * 16;
        let mut count = vec![0usize; 65537];
        for &(k, _) in v.iter() { count[((k >> shift) & 0xffff) as usize + 1] += 1; }
        if count.iter().any(|&c| c == v.len()) { continue; }
        for i in 0..65536 { count[i + 1] += count[i]; }
        tmp.resize(v.len(), (0, 0));
        for &(k, i) in v.iter() { let d = ((k >> shift) & 0xffff) as usize; tmp[count[d]] = (k, i); count[d] += 1; }
        std::mem::swap(v, tmp);
    }
}

fn main() {
    let n = 60000usize;
    let mut rng = Rng(88172645463325252);
    // strictly increasing keys: exposure second in the high bits, tie rank in the low 16 bits
    let mut keys = Vec::with_capacity(n);
    let mut t: u64 = 1_262_304_000; let mut rank: u64 = 0;
    for _ in 0..n {
        if rng.next() % 4 == 0 { rank += 1; } else { t += 1 + rng.next() % 4000; rank = 0; }
        keys.push((t << 16) | rank);
    }
    // objects allocated in key order, interleaved with junk so they are spread over the heap
    let mut objs: Vec<Box<Obj>> = Vec::with_capacity(n);
    let mut junk: Vec<Vec<u8>> = Vec::new();
    for &k in &keys {
        objs.push(Box::new(Obj { key: k, _pad: [0; 6] }));
        for _ in 0..3 { junk.push(vec![0u8; 32 + (rng.next() % 200) as usize]); }
    }
    let sorted: Vec<*const Obj> = objs.iter().map(|b| &**b as *const Obj).collect();
    let mut reversed = sorted.clone(); reversed.reverse();
    let mut shuffled = sorted.clone();
    for i in (1..n).rev() { let j = (rng.next() % (i as u64 + 1)) as usize; shuffled.swap(i, j); }
    // sorted order with 600 items (1%) taken out by position and appended in random order
    let mut appended: Vec<*const Obj> = Vec::new();
    let mut extra: Vec<*const Obj> = Vec::new();
    for (i, p) in sorted.iter().enumerate() { if i % 100 == 7 { extra.push(*p); } else { appended.push(*p); } }
    for i in (1..extra.len()).rev() { let j = (rng.next() % (i as u64 + 1)) as usize; extra.swap(i, j); }
    let tail_n = extra.len();
    appended.extend(extra);
    // sorted order with 5 items appended in random order (a small batch)
    let mut small: Vec<*const Obj> = Vec::new();
    let mut small_extra: Vec<*const Obj> = Vec::new();
    for (i, p) in sorted.iter().enumerate() { if i % 12000 == 7 { small_extra.push(*p); } else { small.push(*p); } }
    small_extra.reverse();
    small.extend(small_extra);
    println!("rustc {}  n={}  1% tail items={}", option_env!("RUSTC_VERSION").unwrap_or("?"), n, tail_n);

    let inputs: [(&str, &Vec<*const Obj>); 5] = [("sorted", &sorted), ("reversed", &reversed), ("shuffled", &shuffled), ("sorted+1% tail", &appended), ("sorted+5 tail", &small)];
    println!("{:<16}{:>14}{:>14}{:>14}{:>14}{:>14}{:>14}", "", "ptr unstable", "ptr stable", "flat unstable", "flat stable", "flat radix", "(ms, median 15)");
    for (name, input) in inputs.iter() {
        let reps = 15;
        let a = time(reps, || { let mut v = (*input).clone(); v.sort_unstable_by(|a, b| unsafe { (**a).key.cmp(&(**b).key) }); assert!(unsafe { (*v[0]).key == keys[0] }); });
        let b = time(reps, || { let mut v = (*input).clone(); v.sort_by(|a, b| unsafe { (**a).key.cmp(&(**b).key) }); assert!(unsafe { (*v[n - 1]).key == keys[n - 1] }); });
        // flat: read the keys out once (touches every object once), then sort (key, idx) pairs
        let flat_in: Vec<(u64, u32)> = Vec::new(); let _ = flat_in;
        let c = time(reps, || { let mut v: Vec<(u64, u32)> = input.iter().enumerate().map(|(i, p)| (unsafe { (**p).key }, i as u32)).collect(); v.sort_unstable(); assert!(v[0].0 == keys[0]); });
        let d = time(reps, || { let mut v: Vec<(u64, u32)> = input.iter().enumerate().map(|(i, p)| (unsafe { (**p).key }, i as u32)).collect(); v.sort_by_key(|x| x.0); assert!(v[n - 1].0 == keys[n - 1]); });
        let e = time(reps, || { let mut v: Vec<(u64, u32)> = input.iter().enumerate().map(|(i, p)| (unsafe { (**p).key }, i as u32)).collect(); let mut tmp = Vec::new(); radix(&mut v, &mut tmp); assert!(v[0].0 == keys[0] && v[n - 1].0 == keys[n - 1]); });
        println!("{:<16}{:>14.2}{:>14.2}{:>14.2}{:>14.2}{:>14.2}", name, a, b, c, d, e);
    }
    drop(junk);
}
