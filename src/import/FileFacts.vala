/* SPDX-FileCopyrightText: 2026 Shotwell contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// What the import knows about one file, read once and read by every stage after it
// (docs/import-pipeline-design.md, P3): the one object that carries the facts of a file from one stage
// to the next.
//
// The bytes of the file stay in `contents` until the file is imported or dropped, so that the hash, the
// metadata, the decode and the copy into the library are all made from the one read of the file. They
// are counted in a ByteBudget through `hold`, which is why a file must be dropped with release(), or
// by freeing the object: the budget is given back exactly once either way. The hold of a unit's bytes (the RAW
// file and its JPEG) is in the facts of its first member.
//
// The reader makes the facts of a file that is there. A download's are made by the prepare function of its item,
// which has its bytes, and are hashed by the reader: until then `hashes` is null, and nothing reads them.
//
// A file above the size the pipeline holds in memory is streamed (docs/import-pipeline-design.md, P1): its bytes are
// in `copy`, the file they were written to in the library, or only in the file itself if it is not copied, and
// `contents` is null until the analysis maps the file. The names claimed for its unit, and the record they are in,
// go with the first member's facts until the write takes them; release() deletes them if it does not.
//
// The path and the place of the file in the order of the import are the item's (ImportItem), which holds the facts.
public class FileFacts {
    public int64 size;
    // the modification time in seconds since the epoch, as stat() has it
    public int64 mtime;
    public ContentHashes? hashes;
    // the whole file; null once released
    public Bytes? contents;
    public BudgetHold? hold;
    public File? copy = null;
    private File[]? claimed = null;
    private ImportMadeFiles? claim = null;
    
    public FileFacts(int64 size, int64 mtime, ContentHashes? hashes, Bytes? contents, BudgetHold? hold = null) {
        this.size = size;
        this.mtime = mtime;
        this.hashes = hashes;
        this.contents = contents;
        this.hold = hold;
    }
    
    // The facts of a download, before the reader hashes them; it has no modification time
    public FileFacts.downloaded(Bytes contents, BudgetHold? hold) {
        this(contents.length, 0, null, contents, hold);
    }
    
    // A download that was written straight to `copy`, before the reader hashes it
    public FileFacts.downloaded_to(File copy, BudgetHold? hold) throws Error {
        this(copy.query_info(FileAttribute.STANDARD_SIZE, FileQueryInfoFlags.NONE).get_size(), 0, null, null, hold);
        this.copy = copy;
    }
    
    public void set_claim(File[] claimed, ImportMadeFiles claim) {
        this.claimed = claimed;
        this.claim = claim;
    }
    
    public File[]? get_claimed() {
        return claimed;
    }
    
    // The record of the claimed names, for the write, which then owns it; null if none
    public ImportMadeFiles? take_claim(out File[]? names) {
        names = (owned) claimed;
        ImportMadeFiles? taken = (owned) claim;
        claimed = null;
        
        return taken;
    }
    
    // Lets go of the bytes, gives back what they hold in the budget, and deletes the names claimed for the unit if
    // the write did not take them. Safe to call more than once.
    public void release() {
        contents = null;
        if (hold != null)
            hold.release();
        File[]? names;
        ImportMadeFiles? unclaimed = take_claim(out names);
        if (unclaimed != null)
            unclaimed.undo();
    }
}
