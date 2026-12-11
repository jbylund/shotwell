/* SPDX-FileCopyrightText: 2016 Software Freedom Conservancy Inc.
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

public class Thumbnail : MediaSourceItem {
    // Collection properties Thumbnail responds to
    // SHOW_TAGS (bool)
    public const string PROP_SHOW_TAGS = CheckerboardItem.PROP_SHOW_SUBTITLES;
    // SIZE (int, scale)
    public const string PROP_SIZE = "thumbnail-size";
    // SHOW_RATINGS (bool)
    public const string PROP_SHOW_RATINGS = "show-ratings";
    
    public static int MIN_SCALE {
        get {
            return 72;
        }
    }
    public static int MAX_SCALE {
        get {
            return ThumbnailCache.Size.LARGEST.get_scale();
        }
    }
    public static int DEFAULT_SCALE {
        get {
            return ThumbnailCache.Size.MEDIUM.get_scale();
        }
    }
    
    public const Gdk.InterpType LOW_QUALITY_INTERP = Gdk.InterpType.NEAREST;
    public const Gdk.InterpType HIGH_QUALITY_INTERP = Gdk.InterpType.BILINEAR;
    
    private const int HQ_IMPROVEMENT_MSEC = 100;
    
    private MediaSource media;
    private string? filename_collation_key = null;
    private int scale;
    private Dimensions original_dim;
    private Dimensions dim;
    private Gdk.Pixbuf unscaled_pixbuf = null;
    private Cancellable cancellable = null;
    private bool hq_scheduled = false;
    private bool hq_reschedule = false;
    // this is cached locally because there are situations where the constant calls to is_exposed()
    // was showing up in sysprof
    private bool exposure = false;
    private bool tag_handlers_connected = false;
    
    public Thumbnail(MediaSource media, int scale = DEFAULT_SCALE) {
        // each of these is read once: the dimensions are computed from the transformations of the
        // photo, the name and the comment are read under the photo's lock
        this.with_values(media, media.get_dimensions(), media.get_name(), media.get_comment(), scale);
    }
    
    private Thumbnail.with_values(MediaSource media, Dimensions original_dim, string name,
        string? comment, int scale) {
        base (media, original_dim.get_scaled(scale, true), name, comment);

        this.media = media;
        this.scale = scale;
        
        assert((media is LibraryPhoto) || (media is Video));

        this.original_dim = original_dim;
        dim = original_dim.get_scaled(scale, true);
        
        // initialize title and tags text line so they're properly accounted for when the display
        // size is calculated
        if (is_string_empty(name))
            clear_title();
        if (is_string_empty(comment))
            clear_comment();
        init_tags();
    }

    ~Thumbnail() {
        if (cancellable != null)
            cancellable.cancel();

        disconnect_tag_handlers();
    }
    
    // Only a thumbnail that is exposed reacts to a change of tags (it reads all of them when it is
    // exposed), so it is connected to Tag.global only while it is.  Every handler that is connected
    // to Tag.global is looked at when any handler is disconnected from it, and a library has a
    // thumbnail for each of its photos.
    private void connect_tag_handlers() {
        if (tag_handlers_connected)
            return;
        
        tag_handlers_connected = true;
        Tag.global.container_contents_altered.connect(on_tag_contents_altered);
        Tag.global.items_altered.connect(on_tags_altered);
    }
    
    private void disconnect_tag_handlers() {
        if (!tag_handlers_connected)
            return;
        
        tag_handlers_connected = false;
        Tag.global.container_contents_altered.disconnect(on_tag_contents_altered);
        Tag.global.items_altered.disconnect(on_tags_altered);
    }
    
    // Whether a thumbnail has read its tags when it was made. Only the first one does: a line of
    // text is measured when the thumbnail joins a page, every line without a newline then has the
    // height of the first one measured (see CheckerboardItemText), and with titles and comments
    // hidden (the default) the first one measured is the first thumbnail's line of tags, which this
    // keeps real text.
    private static bool first_tags_read = false;
    
    // A thumbnail's size depends only on whether it has a line of tags (see
    // CheckerboardItem.set_tags_placeholder()). The list of its tags, which takes finding the
    // hierarchy of each of them, is made when it is exposed, which is also when it is drawn and
    // when it answers the mouse.
    private void init_tags() {
        if (!first_tags_read) {
            first_tags_read = true;
            update_tags(true);
            
            return;
        }
        
        Gee.Collection<Tag>? tags = Tag.global.fetch_sorted_for_source(media);
        if (tags == null || tags.size == 0)
            clear_tags();
        else
            set_tags_placeholder();
    }
    
    private void update_tags(bool init = false) {
        Gee.Collection<Tag>? tags = Tag.global.fetch_sorted_for_source(media);
        if (tags == null || tags.size == 0)
            clear_tags();
        else
            set_tags(tags);
    }
    
    private void on_tag_contents_altered(ContainerSource container, Gee.Collection<DataSource>? added,
        bool relinking, Gee.Collection<DataSource>? removed, bool unlinking) {
        if (!exposure)
            return;
        
        bool tag_added = (added != null) ? added.contains(media) : false;
        bool tag_removed = (removed != null) ? removed.contains(media) : false;
        
        // if media source we're monitoring is added or removed to any tag, update tag list
        if (tag_added || tag_removed)
            update_tags();
    }
    
    private void on_tags_altered(Gee.Map<DataObject, Alteration> altered) {
        if (!exposure)
            return;

        foreach (DataObject object in altered.keys) {
            Tag tag = (Tag) object;
            
            if (tag.contains(media)) {
                update_tags();
                
                break;
            }
        }
    }
    
    private void update_title(bool init = false) {
        string title = media.get_name();
        if (is_string_empty(title))
            clear_title();
        else if (!init)
            set_title(title);
    }
    
    private void update_comment(bool init = false) {
        string comment = media.get_comment();
        if (is_string_empty(comment))
            clear_comment();
        else if (!init)
            set_comment(comment);
    }

    protected override void notify_altered(Alteration alteration) {
        if (alteration.has_detail("backing", "master"))
            filename_collation_key = null;
        if (exposure && alteration.has_detail("metadata", "name"))
            update_title();
        if (exposure && alteration.has_detail("metadata", "comment"))
            update_comment();
        
        base.notify_altered(alteration);
    }
    
    public MediaSource get_media_source() {
        return media;
    }
    
    //
    // Comparators
    //

    public static int64 photo_id_ascending_comparator(void *a, void *b) {
        return ((Thumbnail *) a)->media.get_instance_id() - ((Thumbnail *) b)->media.get_instance_id();
    }

    public static int64 title_ascending_comparator(void *a, void *b) {
        int64 result = strcmp(((Thumbnail *) a)->get_natural_collation_key(), ((Thumbnail *) b)->get_natural_collation_key());
        return (result != 0) ? result : photo_id_ascending_comparator(a, b);
    }
    
    public static bool title_comparator_predicate(DataObject object, Alteration alteration) {
        return alteration.has_detail("metadata", "title");
    }
    
    public static int64 exposure_time_ascending_comparator(void *a, void *b) {
        int64 time_a = ((Thumbnail *) a)->media.get_exposure_time_unix();
        int64 time_b = ((Thumbnail *) b)->media.get_exposure_time_unix();

        if (time_a != time_b)
            return (time_a < time_b) ? -1 : 1;
        
        return filename_ascending_comparator(a, b);
    }
    
    public static int64 exposure_time_sort_key(void *a) {
        return ((Thumbnail *) a)->media.get_exposure_time_unix();
    }
    
    public static bool exposure_time_comparator_predicate(DataObject object, Alteration alteration) {
        return alteration.has_detail("metadata", "exposure-time");
    }
    
    public static bool filename_comparator_predicate(DataObject object, Alteration alteration) {
        return alteration.has_detail("metadata", "filename");
    }

    // The collation key of the lower case file name, which the file name sort compares. It is made
    // when first needed and kept until the file of the photo is replaced (backing:master).
    private unowned string get_filename_collation_key() {
        if (filename_collation_key == null) {
            string name = media.get_file().get_basename().down();
            if (!name.validate())
                name = Uri.escape_string(name, Uri.RESERVED_CHARS_ALLOWED_IN_PATH, true);
            
            filename_collation_key = name.collate_key_for_filename();
        }
        
        return filename_collation_key;
    }

    public static int64 filename_ascending_comparator(void *a, void *b) {
        int64 result = strcmp(((Thumbnail *) a)->get_filename_collation_key(),
            ((Thumbnail *) b)->get_filename_collation_key());
        return (result != 0) ? result : photo_id_ascending_comparator(a, b);
    }

    public static int64 rating_ascending_comparator(void *a, void *b) {
        int64 result = ((Thumbnail *) a)->media.get_rating() - ((Thumbnail *) b)->media.get_rating();
        
        return (result != 0) ? result : photo_id_ascending_comparator(a, b);
    }

    // The rating, then the id of the photo, which is how rating_ascending_comparator() orders
    // thumbnails. Rating.REJECTED is -1. An id too large for 48 bits is cut off, which only makes
    // equal keys that the comparator orders.
    public static int64 rating_sort_key(void *a) {
        MediaSource media = ((Thumbnail *) a)->media;
        int64 rating = int64.max((int64) media.get_rating() + 1, 0);
        int64 id = int64.min(media.get_instance_id(), ((int64) 1 << 48) - 1);
        
        return (rating << 48) | id;
    }

    public static bool rating_comparator_predicate(DataObject object, Alteration alteration) {
        return alteration.has_detail("metadata", "rating");
    }
    
    protected override void thumbnail_altered() {
        original_dim = media.get_dimensions();
        dim = original_dim.get_scaled(scale, true);
        
        if (exposure)
            delayed_high_quality_fetch();
        else
            paint_empty();
        
        base.thumbnail_altered();
    }
    
    protected override void notify_collection_property_set(string name, Value? old, Value val) {
        switch (name) {
            case PROP_SIZE:
                resize((int) val);
            break;
            
            case PROP_SHOW_RATINGS:
                notify_view_altered();
            break;
        }
        
        base.notify_collection_property_set(name, old, val);
    }
    
    private void resize(int new_scale) {
        assert(new_scale >= MIN_SCALE);
        assert(new_scale <= MAX_SCALE);
        
        if (scale == new_scale)
            return;
        
        scale = new_scale;
        dim = original_dim.get_scaled(scale, true);
        
        cancel_async_fetch();
        
        if (exposure) {
            // attempt to use an unscaled pixbuf (which is always larger or equal to the current
            // size, and will most likely be larger than the new size -- and if not, a new one will
            // be on its way), then use the current pixbuf if available (which may have to be
            // scaled up, which is ugly)
            Gdk.Pixbuf? resizable = null;
            if (unscaled_pixbuf != null)
                resizable = unscaled_pixbuf;
            else if (has_image())
                resizable = get_image();
            
            if (resizable != null)
                set_image(resize_pixbuf(resizable, dim, LOW_QUALITY_INTERP));
            
            delayed_high_quality_fetch();
        } else {
            clear_image(dim);
        }
    }
    
    private void paint_empty() {
        cancel_async_fetch();
        clear_image(dim);
        unscaled_pixbuf = null;
    }
    
    private void schedule_low_quality_fetch() {
        cancel_async_fetch();
        cancellable = new Cancellable();
        
        ThumbnailCache.fetch_async_scaled(media, ThumbnailCache.Size.SMALLEST, 
            dim, LOW_QUALITY_INTERP, on_low_quality_fetched, cancellable);
    }
    
    private void delayed_high_quality_fetch() {
        if (hq_scheduled) {
            hq_reschedule = true;
            
            return;
        }
        
        Timeout.add_full(Priority.DEFAULT, HQ_IMPROVEMENT_MSEC, on_schedule_high_quality);
        hq_scheduled = true;
    }
    
    private bool on_schedule_high_quality() {
        if (hq_reschedule) {
            hq_reschedule = false;
            
            return true;
        }
        
        cancel_async_fetch();
        cancellable = new Cancellable();
        
        if (exposure) {
            ThumbnailCache.fetch_async_scaled(media, scale, dim,
                HIGH_QUALITY_INTERP, on_high_quality_fetched, cancellable);
        }
        
        hq_scheduled = false;
        
        return false;
    }
    
    private void cancel_async_fetch() {
        // cancel outstanding I/O
        if (cancellable != null)
            cancellable.cancel();
    }
    
    private void on_low_quality_fetched(Gdk.Pixbuf? pixbuf, Gdk.Pixbuf? unscaled, Dimensions dim,
        Gdk.InterpType interp, Error? err) {
        if (err != null)
            critical("Unable to fetch low-quality thumbnail for %s (scale: %d): %s", to_string(), scale,
                err.message);
        
        if (pixbuf != null)
            set_image(pixbuf);
        
        if (unscaled != null)
            unscaled_pixbuf = unscaled;
        
        delayed_high_quality_fetch();
    }
    
    private void on_high_quality_fetched(Gdk.Pixbuf? pixbuf, Gdk.Pixbuf? unscaled, Dimensions dim,
        Gdk.InterpType interp, Error? err) {
        if (err != null)
            critical("Unable to fetch high-quality thumbnail for %s (scale: %d): %s", to_string(), scale, 
                err.message);
        
        if (pixbuf != null)
            set_image(pixbuf);
        
        if (unscaled != null)
            unscaled_pixbuf = unscaled;
    }
    
    public override void exposed() {
        exposure = true;
        
        if (!has_image())
            schedule_low_quality_fetch();
        
        connect_tag_handlers();
        
        update_title();
        update_comment();
        update_tags();
        
        base.exposed();
    }
    
    public override void unexposed() {
        exposure = false;
        
        disconnect_tag_handlers();
        
        paint_empty();
        
        base.unexposed();
    }

    protected override Gdk.Pixbuf? get_top_right_trinket(int scale) {
        Flaggable? flaggable = media as Flaggable;
        
        if (!(flaggable != null && flaggable.is_flagged()))
            return null;

        return Resources.get_flagged_trinket(scale);

    }
    
    protected override Gdk.Pixbuf? get_bottom_left_trinket(int scale) {
        Rating rating = media.get_rating();
        bool show_ratings = (bool) get_collection_property(PROP_SHOW_RATINGS, false);
        
        return (rating != Rating.UNRATED && show_ratings)
            ? Resources.get_rating_trinket(rating, scale) : null;
    }

    protected override Gdk.Pixbuf? get_top_left_trinket(int scale) {
        return (media is Video) ? Resources.get_video_trinket (scale) : null;
    }
}
