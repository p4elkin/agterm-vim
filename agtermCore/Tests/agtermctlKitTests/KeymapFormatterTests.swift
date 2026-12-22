import Testing
import agtermCore
@testable import agtermctlKit

struct KeymapFormatterTests {
    // an `nmap` bind shows in no other section, so the listing is the only place the mode is diagnosable.
    @Test func formatsKeymapWithTheNormalModeSection() {
        let parsed = parseKeymap("nmap s toggle_split\nnmap space>n new_session\n")
        let payload = ControlKeymap.project(keymap: parsed.keymap, diagnostics: parsed.diagnostics,
                                            path: "/tmp/keymap.conf")

        let out = SocketClient.formatKeymap(payload)

        #expect(out.contains("normal mode:"))
        #expect(out.contains("    s  toggle_split"))
        #expect(out.contains("    space>n  new_session"))
    }

    @Test func formatsKeymapShowingTheModeWordOnlyWhereItChangesTheOutcome() {
        let parsed = parseKeymap("""
        nmap s toggle_scratch insert
        nmap space>n new_session normal
        nmap j next_session
        """)
        let payload = ControlKeymap.project(keymap: parsed.keymap, diagnostics: parsed.diagnostics,
                                            path: "/tmp/keymap.conf")

        let out = SocketClient.formatKeymap(payload)

        #expect(out.contains("    s  toggle_scratch  insert"))
        #expect(out.contains("    space>n  new_session  normal"))
        #expect(out.contains("    j  next_session\n") || out.hasSuffix("    j  next_session"),
                "a bind on its action's default carries no third column")
    }

    // the compatibility invariant: the same `|`-free fixture agtermCoreTests pins, rendered exactly as the
    // pre-alternatives formatter rendered it — every expected byte below came from that formatter.
    @Test func formatsAPipeFreeKeymapByteIdenticallyToThePreAlternativesOutput() {
        let fixture = """
        # regression fixture: no `|` anywhere, no multi-chord map
        map cmd+shift+e toggle_split
        map t toggle_sidebar
        map ctrl+cmd+left focus_left_pane
        map cmd+w new_session

        command "Deploy" cmd+shift+y ./deploy.sh
        command "Open Notes" vim {AGT_SESSION_PWD}/notes.md
        command "Clash" command+shift+e echo clash
        command "First" control+shift+g echo one
        command "Second" ctrl+shift+g echo two
        """
        let parsed = parseKeymap(fixture)
        let payload = ControlKeymap.project(keymap: parsed.keymap, diagnostics: parsed.diagnostics,
                                            path: "/tmp/keymap.conf")

        #expect(SocketClient.formatKeymap(payload) == """
        keymap: /tmp/keymap.conf

        actions:
            new_window                  cmd+opt+n
            rename_window               -
            delete_window               -
            previous_window             -
            next_window                 -
            new_workspace               cmd+shift+n
            rename_workspace            -
            delete_workspace            -
            new_session                 cmd+n
            new_root_session            -
            open_directory              cmd+o
            rename_session              -
            duplicate_session           -
            new_companion               -
            duplicate_companion         -
            convert_companion           -
            close_session               cmd+w
            reopen_recent               cmd+shift+t
            undo_close                  cmd+z
            clear_status                -
            increase_font_size          cmd++
            decrease_font_size          cmd+-
            reset_font_size             cmd+0
          * toggle_split                cmd+shift+e
            toggle_horizontal_split     cmd+shift+d
            toggle_scratch              cmd+j
            toggle_terminal_zoom        cmd+shift+return
            toggle_overlay              cmd+shift+j
            reload_page                 cmd+r
            toggle_search               cmd+f
          * toggle_sidebar              t
            select_theme                -
            toggle_fullscreen           ctrl+cmd+f
            toggle_flagged_view         -
            toggle_flag                 cmd+shift+f
            focus_workspace             -
            toggle_workspace_filter     -
            previous_workspace          -
            next_workspace              -
            toggle_workspace_collapse   -
          * focus_left_pane             ctrl+cmd+left
            focus_right_pane            cmd+opt+right
            previous_session            cmd+opt+up
            next_session                cmd+opt+down
            previous_attention_session  ctrl+opt+up
            next_attention_session      ctrl+opt+down
            first_session               -
            last_session                -
            session_back                cmd+[
            session_forward             cmd+]
            quick_terminal              ctrl+`
            session_palette             ctrl+p
            command_palette             ctrl+shift+p
            custom_command_palette      ctrl+shift+o
            show_attention              ctrl+shift+i
            dashboard                   cmd+shift+g
            normal_mode                 -
            overlay_redirect_toggle     -
            new_session_in_workspace    -
            rebased_toggle              -
            attach_remote               cmd+shift+r
            open_remote_window          -
            detached_sessions           -
            new_remote_session          -
            attach_remote_attention     cmd+opt+shift+r
            edit_flagged_sessions       -
            edit_focused_workspaces     -
            snooze_1h                   -
            snooze_4h                   -
            snooze_8h                   -
            snooze_1d                   -
            snooze_2d                   -
            snooze_1w                   -
            go_to_snoozed               -

        commands:
            Deploy  cmd+shift+y
            Open Notes  (palette only)
            Clash  (palette only)
            First  (palette only)
            Second  (palette only)

        diagnostics:
            line 5: chord conflicts with built-in 'close_session'; map skipped
            custom command 'Clash' shortcut 'command+shift+e' conflicts with a built-in; keybind dropped
            custom command 'First' shortcut 'control+shift+g' conflicts with custom command 'Second'; keybind dropped
            custom command 'Second' shortcut 'ctrl+shift+g' conflicts with custom command 'First'; keybind dropped
        """)
    }

    // a bare name is a built-in; a command target must not read as one.
    @Test func formatsANormalModeCommandBindWithItsQuotedName() {
        let parsed = parseKeymap("""
        command "Annotate" cmd+shift+e echo hi
        nmap e "Annotate"
        nmap s toggle_split
        """)
        let payload = ControlKeymap.project(keymap: parsed.keymap, diagnostics: parsed.diagnostics,
                                            path: "/tmp/keymap.conf")

        let out = SocketClient.formatKeymap(payload)

        #expect(out.contains("    e  command \"Annotate\""))
        #expect(out.contains("    s  toggle_split"))
    }

    @Test func formatsKeymapWithoutOptionalSectionsWhenEmpty() {
        let payload = ControlKeymap.project(keymap: Keymap(builtinOverrides: [:], commands: []),
                                            diagnostics: [], path: "/tmp/keymap.conf")

        let out = SocketClient.formatKeymap(payload)

        #expect(!out.contains("commands:"))
        #expect(!out.contains("normal mode:"))
        #expect(!out.contains("diagnostics:"))
        #expect(!out.contains("menu:"), "menu is omitted, not printed empty, when the caller supplied none")
        #expect(out.contains("close_session"))
    }
}
