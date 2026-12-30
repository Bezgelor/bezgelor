defmodule BezgelorWorld.CommandPermissions do
  @moduledoc """
  The permission each chat command needs (docs/design/roles-and-permissions.md). Every verb that
  `BezgelorWorld.Handler.ClientChatHandler` dispatches has an entry here; an entry names the key its
  forms need by default and the forms that need another one. The keys are declared, with their
  domain and risk tier, in `BezgelorDb.Authorization.Registry`; a key that is not declared fails
  the compile.

  A form is a list of words matched against the start of the command's arguments: `["list"]`
  matches `/c title list` and anything after it; `:end` matches the end of the line, so
  `[:end]` is the bare verb and `["pinatas", :end]` is `/c loot pinatas` with nothing after it.
  The longest matching form wins; with none, the verb's default applies. The default is the
  verb's most powerful key, so a misspelt or new sub-command never needs less than the rest.

  `:public` marks a command or form anyone may use: the player commands
  (`BezgelorWorld.PlayerCommands`, `help`) and the service forms that only show your own state or
  stand in for a purchase (`BezgelorWorld.Services.Commands.public?/2`).

  **Tester forms.** The forms in `tester_forms/0` are the Field Kit's tester tools
  (`BezgelorWorld.FieldKit.Requests`): each acts on the tester's own character, or on the creature
  it targets (the target kill hits creatures only), or on the tester's own account (`store coins`,
  testing server only), and nothing else. `item add`, `item fill` and `item clear-filler` change only
  the typing character's own bags; they are tester forms because the tester replication steps
  need items and full bags, and `teleport coordinates` and `teleport location` move only the typing character; only the testing realm gives its accounts the Tester role. An account that holds `tester.tools` (the Tester role, every account
  on the testing realm) may run them without the form's own key. The key is restricted and not
  staff (`BezgelorDb.Authorization.Registry.staff_keys/0`), so a tester gets no admin page and no
  other command.
  """

  alias BezgelorDb.Authorization.Registry

  @type key :: String.t() | :public
  @type form :: {[String.t() | :end], key()}

  # {verb, default key, forms}. Aliases are listed in @aliases.
  @commands [
    # For everyone (docs/players/typing-commands.md)
    {"bug", :public, []},
    {"idea", :public, []},
    {"remember", :public, []},
    {"stuck", :public, []},
    {"where", :public, []},
    {"leave", :public, []},
    {"why", :public, []},
    {"known", :public, []},
    {"progress", :public, []},
    {"guess", :public, []},
    {"wip", :public, []},
    {"news", :public, []},
    {"help", :public, []},

    # Getting around
    {"teleport", "characters.teleport", []},
    {"bindpoint", "characters.manage_bindpoint", [{[:end], :public}]},
    {"recall", "characters.manage_bindpoint", []},

    # Character
    {"character", "characters.set_resources",
     [
       {["xp"], "characters.modify_level"},
       {["level"], "characters.modify_level"},
       {["effectivelevel"], "characters.modify_level"},
       {["stat"], "characters.modify_level"}
     ]},
    {"death", "world.death_rules",
     [
       {[:end], "characters.view"},
       {["status"], "characters.view"},
       {["kill"], "characters.kill"},
       {["revive"], "characters.revive"},
       {["cooldown"], "characters.revive"},
       {["god"], "world.death_rules"}
     ]},
    {"mount", "collections.grant_mounts", []},
    {"achievement", "collections.grant_achievements",
     [{["info"], "characters.view"}, {["list"], "characters.view"}]},
    {"title", "collections.grant_titles", [{["list"], "characters.view"}]},
    {"reputation", "characters.modify_reputation", [{["list"], "characters.view"}]},
    {"costume", "collections.grant_costumes", [{["list"], "characters.view"}]},
    {"dye", "collections.grant_costumes", [{["list"], "characters.view"}]},
    {"pet", "collections.grant_mounts", [{["list"], "characters.view"}]},
    {"tradeskill", "economy.grant_items",
     [
       {[:end], "characters.view"},
       {["info"], "characters.view"},
       {["learn"], "characters.manage_tradeskills"},
       {["xp"], "characters.manage_tradeskills"},
       {["schematic"], "characters.manage_tradeskills"},
       {["points"], "characters.manage_tradeskills"},
       {["cooldown"], "characters.manage_tradeskills"},
       {["salvage"], "characters.manage_tradeskills"},
       {["vouchers"], "economy.grant_currency"},
       {["satchel"], "economy.grant_items"}
     ]},

    # Items and money
    {"item", "characters.modify_items", []},
    {"currency", "economy.grant_currency", []},
    {"bank", "characters.manage_bank", [{[:end], :public}, {["buyslot", :end], :public}]},
    {"durability", "characters.manage_durability", [{[:end], :public}]},

    # Quests and paths
    {"quest", "quests.modify", [{["list"], "characters.view"}, {["info"], "characters.view"}]},
    # The test plan (BezgelorWorld.Testing): list, run a case's setup line (which also needs that
    # line's own permission), report a result. Tester forms, so testers on a testing realm may.
    # Whose verdict settles a case alone is a permission of its own (testing.decide), not a form.
    {"test", "quests.modify", []},
    {"path", "characters.manage_paths",
     [{[:end], "characters.view"}, {["info"], "characters.view"}]},
    {"datacube", "characters.modify_lore", [{["list"], "characters.view"}]},
    {"archive", "characters.modify_lore", [{["list"], "characters.view"}]},
    {"map", "characters.modify_lore", [{["info"], "characters.view"}]},
    {"tutorial", "characters.modify_lore", [{["list"], "characters.view"}]},
    {"zonecompletion", "characters.view", []},

    # World and events
    {"event", "events.manage", [{["list"], "server.view_logs"}]},
    {"holiday", "events.manage", [{[:end], "server.view_logs"}]},
    {"challenge", "characters.manage_challenges", [{["list"], "characters.view"}]},
    {"instance", "instances.close",
     [
       {["enter"], "instances.enter"},
       {["join"], "instances.enter"},
       {["leave"], "instances.enter"},
       {["reset"], "instances.reset_lockouts"},
       {["list"], "instances.view"},
       {["info"], "instances.view"}
     ]},
    {"matching", "instances.close",
     [
       {["status"], "server.view_logs"},
       {["maps"], "server.view_logs"},
       {["queue"], "matching.queue"},
       {["random"], "matching.queue"},
       {["role"], "matching.queue"},
       {["accept"], "matching.queue"},
       {["decline"], "matching.queue"},
       {["leave"], "matching.queue"},
       {["exit"], "matching.queue"},
       {["enter"], "matching.queue"}
     ]},
    {"house", "housing.manage",
     [
       {[:end], "characters.teleport"},
       {["home"], "characters.teleport"},
       {["visit"], "characters.teleport"},
       {["leave"], "characters.teleport"},
       {["info"], "housing.view"},
       {["here"], "housing.view"},
       {["decor", "lookup"], "housing.view"}
     ]},
    {"warplot", "housing.manage",
     [
       {[:end], "characters.teleport"},
       {["leave"], "characters.teleport"},
       {["info"], "housing.view"},
       {["plugs"], "housing.view"}
     ] ++
       for(word <- ~w(queue battle score node paks use upgrade repair boss hit drain), do: {[word], "instances.close"})},
    {"loot", "loot.pinata", [{["pinatas", :end], "loot.view"}, {["pinatas"], "loot.manage"}]},

    # Account and store
    {"account", "economy.grant_currency",
     [
       {["currency", "list"], "users.view"},
       {["item", "list"], "users.view"},
       {["item"], "economy.grant_items"},
       {["entitlement", "list"], "users.view"},
       {["entitlement"], "accounts.grant_entitlements"}
     ]},
    {"store", "store.manage",
     [
       {["mode", :end], "store.view"},
       {["list"], "store.view"},
       {["info"], "store.view"},
       {["coins"], "economy.grant_currency"}
     ]},
    {"rewardtrack", "economy.grant_rewards", [{["list"], "store.view"}]},
    {"dailylogin", "economy.grant_rewards", [{[:end], "store.view"}]},

    # Social
    {"guild", "guilds.manage",
     [
       {[:end], "guilds.view"},
       {["influence"], "guilds.manage_bank"},
       {["money"], "guilds.manage_bank"},
       {["give"], "guilds.manage_bank"},
       {["perk"], "guilds.manage_bank"}
     ]},

    # Debugging
    {"latency", "server.view_metrics", []},
    {"script", "world.scripts",
     [
       {["list"], "server.view_logs"},
       {["errors"], "server.view_logs"},
       {["reload"], "server.reload_data"}
     ]},
    {"scene", "world.scripts", []},
    {"place", "world.scripts", []},
    {"creature", "world.creatures", []},
    {"events", "stream.debug", [{["status"], "stream.view"}]}
  ]

  @aliases %{"port" => "teleport", "tele" => "teleport", "tp" => "teleport"}

  # The tester tools: each form acts on the typing character only, or on the creature it targets
  # (`loot pinata kill`, creatures only: testers need it for loot and kill objectives). Exactly the
  # Field Kit's tester ops and the steps of a quest setup, and `store coins` (premium coins for the
  # tester's own account; the command itself answers only on the testing server).
  @tester_key "tester.tools"
  @tester_forms [
    ["quest", "info"],
    ["quest", "list"],
    ["quest", "add"],
    ["quest", "prep"],
    ["quest", "complete"],
    ["quest", "finish"],
    ["quest", "reset"],
    ["quest", "step"],
    ["quest", "setup"],
    ["test", "list"],
    ["test", "setup"],
    ["test", "report"],
    ["teleport", "quest"],
    ["teleport", "next"],
    ["teleport", "npc"],
    ["teleport", "challenge"],
    ["teleport", "coordinates"],
    ["teleport", "location"],
    ["character", "level"],
    ["character", "xp"],
    ["death", "revive"],
    ["death", "kill"],
    ["loot", "pinata", "kill"],
    ["item", "add"],
    ["item", "fill"],
    ["item", "clear-filler"],
    ["store", "coins"]
  ]

  Registry.fetch!(@tester_key)

  for {verb, default, forms} <- @commands,
      key <- [default | Enum.map(forms, &elem(&1, 1))],
      key != :public do
    Registry.fetch!(key)
    _ = verb
  end

  @by_verb Map.new(@commands, fn {verb, default, forms} ->
             {verb, {default, Enum.sort_by(forms, fn {words, _} -> -length(words) end)}}
           end)

  @doc "Every verb with an entry, aliases included."
  @spec verbs() :: [String.t()]
  def verbs, do: Enum.map(@commands, &elem(&1, 0)) ++ Map.keys(@aliases)

  @doc "The entries: `{verb, default key, forms}`."
  @spec commands() :: [{String.t(), key(), [form()]}]
  def commands, do: @commands

  @doc "The verb an alias stands for (`tp` is `teleport`)."
  @spec canonical(String.t()) :: String.t()
  def canonical(verb), do: Map.get(@aliases, verb, verb)

  @doc """
  The permission a command line (split into words) needs: `:public`, a key, or `:unknown` for a
  verb with no entry (the handler answers "Unknown command").
  """
  @spec required([String.t()]) :: key() | :unknown
  def required([]), do: :public

  def required([verb | args]) do
    case Map.get(@by_verb, canonical(verb)) do
      nil ->
        :unknown

      {default, forms} ->
        Enum.find_value(forms, default, fn {words, key} ->
          if form_matches?(words, args), do: key
        end)
    end
  end

  defp form_matches?([], _args), do: true
  defp form_matches?([:end], args), do: args == []
  defp form_matches?([word | rest], [word | args]), do: form_matches?(rest, args)
  defp form_matches?(_, _), do: false

  @doc "The key that lets a tester run the tester forms (`tester_forms/0`) on its own character."
  @spec tester_key() :: String.t()
  def tester_key, do: @tester_key

  @doc "The command forms (their first words) the Tester role may run on its own character."
  @spec tester_forms() :: [[String.t()]]
  def tester_forms, do: @tester_forms

  @doc """
  Whether a command line (split into words) is one of the tester forms. Aliases count (`tp quest`
  is `teleport quest`); the words after the form are its arguments.
  """
  @spec tester_form?([String.t()]) :: boolean()
  def tester_form?([]), do: false

  def tester_form?([verb | args]) do
    parts = [canonical(verb) | args]
    Enum.any?(@tester_forms, &List.starts_with?(parts, &1))
  end

  @doc "Every key a chat command can need."
  @spec keys() :: [String.t()]
  def keys do
    for {_verb, default, forms} <- @commands,
        key <- [default | Enum.map(forms, &elem(&1, 1))],
        key != :public,
        uniq: true,
        do: key
  end
end
