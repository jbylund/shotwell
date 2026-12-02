/* SPDX-FileCopyrightText: Software Freedom Conservancy Inc.
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// The parts of the application that src/sidebar/Tree.vala, Branch.vala, Entry.vala and common.vala
// refer to, with just enough behaviour to compile and to run a Sidebar.Tree on its own.

public class Page : Object {
    public void destroy() {
    }

    public GLib.MenuModel? get_page_context_menu_model() {
        return null;
    }
}

public class MediaSource : Object {
}

public class DragAndDropHandler {
    public class MediaListWrapper : Object {
        private Gee.Collection<MediaSource> data;

        public MediaListWrapper(Gee.Collection<MediaSource> data) {
            Object();

            this.data = data;
        }

        public Gee.Collection<MediaSource> unwrap() {
            return data;
        }
    }
}

namespace Resources {
    // No resource of this name exists, so the tree's context menu setup takes its error path.
    public string get_ui(string filename) {
        return "/test/sidebar/ui/" + filename;
    }
}

public GLib.MenuModel get_menu_model_from_builder(Gtk.Builder builder, string id) {
    return new GLib.Menu();
}

public inline string guarded_markup_escape_text(string? plain) {
    return (plain != null && plain != "" && plain.validate()) ? Markup.escape_text(plain) : "";
}

public class Tag : Object {
}

public abstract class Command : Object {
}

public class NewRootTagCommand : Command {
    public Tag get_created_tag() {
        return new Tag();
    }
}

public class CommandManager : Object {
    public void execute(Command command) {
    }
}

public class SavedSearchDialog : Object {
    public void present() {
    }
}

public class AppWindow : Object {
    public static void error_message(string message, Gtk.Window? parent = null, bool panic = false) {
        GLib.message("AppWindow.error_message: %s", message);
    }

    public static CommandManager get_command_manager() {
        return new CommandManager();
    }
}

public class Application : Object {
    public static Application get_instance() {
        return new Application();
    }

    public void panic() {
    }
}

public class LibraryWindow : Object {
    public static LibraryWindow get_app() {
        return new LibraryWindow();
    }

    public void rename_tag_in_sidebar(Tag tag) {
    }
}
