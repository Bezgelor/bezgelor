defmodule BezgelorMod.RulesetsTest do
  @moduledoc """
  The module with its database and its own process, asked as core asks it: `command/3`, `filter/3`, `check/3` and
  `handle_event/3`. What it does to the game goes to a stand-in for the module API, which tells the test.
  """
  use BezgelorDb.DataCase

  @moduletag :capture_log

  import Ecto.Query, only: [from: 2]

  alias Bezgelor.Hooks

  alias Bezgelor.Hooks.{
    CharacterDeleted,
    CharacterLevelUp,
    MayInteract,
    PlayerDeath,
    PlayerLogin,
    QuestCompleted,
    ReputationChanged,
    XpAward,
    ZoneExplored
  }

  alias Bezgelor.Module.{Api, Caller}
  alias BezgelorDb.Repo
  alias BezgelorDb.Schema.Character
  alias BezgelorMod.Rulesets, as: Mod
  alias BezgelorMod.Rulesets.{Runs, Store}

  # MapZone: Galeras, and Northern Wilds, a starting area.
  @galeras_map 16
  @starting_map 1

  defmodule Backend do
    @moduledoc "The module API for the tests: says what it is asked, and can refuse a mail."
    def tell(%{module: :rulesets}, id, text) do
      state = with %{state: state} <- Runs.get(id, :hardcore), do: state
      send(:rulesets_test, {:told, id, text, state})
      :ok
    end

    def grant_title(_ctx, id, title) do
      send(:rulesets_test, {:title, id, title})
      :ok
    end

    def mail_reward(_ctx, id, reward) do
      send(:rulesets_test, {:mail, id, reward.key, reward.items})
      :persistent_term.get(:rulesets_test_mail, {:ok, :sent})
    end
  end

  setup do
    :ok = BezgelorDb.Modules.migrate(Mod.migrations_path(), "mod_rulesets")
    previous = Api.backend()
    Process.register(self(), :rulesets_test)
    Api.put_backend(Backend)

    on_exit(fn ->
      Api.put_backend(previous)
      Hooks.put_settings(:rulesets, %{})
      :persistent_term.erase(:rulesets_test_mail)
    end)

    offer(
      ~w(hardcore slow_and_steady exhaustion vagrant lunatic trial_of_heroism boaring_adventure together_forever)
    )

    start_supervised!(Store)
    {_account, character} = account_with_character()
    {:ok, me: caller(character)}
  end

  defp offer(names, more \\ %{}) do
    offers = Map.new(names, &{:"offer_#{&1}", true})

    Bezgelor.Module.Settings.defaults(Mod.settings())
    |> Map.merge(offers)
    |> Map.merge(more)
    |> then(&Hooks.put_settings(:rulesets, &1))
  end

  defp caller(character, opts \\ []) do
    struct!(
      Caller,
      [
        character_id: character.id,
        account_id: character.account_id,
        name: character.name,
        level: 1,
        in_world?: true,
        group: [character.id],
        worn: fn -> [] end,
        can?: fn _key -> false end
      ] ++ opts
    )
  end

  defp another(opts \\ []) do
    {_account, character} = account_with_character()
    caller(character, opts)
  end

  defp type(me, line),
    do: "ruleset" |> Mod.command(String.split(line), me) |> Enum.join("\n")

  defp join(me, name) do
    assert type(me, "#{name} confirm") =~ "You have taken on"
    me
  end

  defp ctx, do: %{settings: Hooks.settings(:rulesets)}

  defp kill(me),
    do:
      Mod.filter(
        :xp_award,
        XpAward.new(100, 2, source: :kill, character_id: me.character_id),
        ctx()
      )

  defp deal(me, kind, other \\ nil) do
    deal = %MayInteract{
      kind: kind,
      character_id: me.character_id,
      level: me.level,
      other_character_id: other && other.character_id,
      other_level: other && other.level
    }

    Mod.check(:may_interact, deal, ctx())
  end

  defp die(me, opts \\ []) do
    death =
      struct!(
        PlayerDeath,
        [
          character_id: me.character_id,
          name: me.name,
          level: 12,
          place: :open,
          cause: :creature,
          killer: %{type: :creature, name: "Skeech Raider", creature_id: 1, character_id: nil}
        ] ++ opts
      )

    {:ok, %{}} = Mod.handle_event(:player_death, death, %{})
  end

  defp level_up(me, level) do
    event = %CharacterLevelUp{
      character_id: me.character_id,
      name: me.name,
      from: level - 1,
      level: level
    }

    {:ok, %{}} = Mod.handle_event(:character_level_up, event, %{})
  end

  defp login(me, level) do
    {:ok, %{}} =
      Mod.handle_event(
        :player_login,
        %PlayerLogin{character_id: me.character_id, level: level},
        %{}
      )
  end

  defp state(me, ruleset), do: Runs.get(me.character_id, ruleset).state

  describe "taking on a ruleset" do
    test "is not possible where the server offers none", %{me: me} do
      offer([])
      assert type(me, "") =~ "offers no rulesets"
      assert type(me, "hardcore confirm") =~ "not offered"
      assert Store.active(me.character_id) == []
    end

    test "puts its rules on this character alone, until the server starts again and after", %{
      me: me
    } do
      other = another()
      assert type(me, "") =~ "Slow & Steady: "
      assert type(me, "slow") =~ "/c ruleset slow confirm"
      assert kill(me).amount == 100

      answer = type(me, "slow confirm")
      assert answer =~ "You have taken on Slow & Steady"
      assert answer =~ "/c ruleset public on"
      assert kill(me).amount == 50
      assert kill(other).amount == 100

      :ok = stop_supervised(Store)
      assert kill(me).amount == 100
      start_supervised!(Store)
      assert kill(me).amount == 50
    end

    test "needs a low level, and Lunatic the first", %{me: me} do
      assert type(%{me | level: 4}, "hardcore confirm") =~ "up to level 3"
      assert type(%{me | level: 2}, "lunatic confirm") =~ "of level 1"
      assert type(%{me | level: 3}, "hardcore confirm") =~ "You have taken on"
    end

    test "needs a character alive and in the world", %{me: me} do
      for opts <- [%{dead?: true}, %{in_world?: false}],
          do: assert(type(Map.merge(me, opts), "hardcore confirm") =~ "alive and in the world")

      assert Store.active(me.character_id) == []
    end

    test "combines, but not with one that excludes it", %{me: me} do
      me |> join("lunatic") |> join("hardcore")
      assert type(me, "exhaustion confirm") =~ "cannot be combined with Lunatic"
      assert Store.active(me.character_id) == [:hardcore, :lunatic]
      # Two requests at once: the store looks again.
      assert Store.join(me.character_id, :slow_and_steady, 1) == {:error, {:conflict, :lunatic}}
    end

    test "happens once for each", %{me: me} do
      join(me, "vagrant")
      assert type(me, "vagrant leave") =~ "for good"
      assert type(me, "vagrant leave confirm") =~ "You have left Vagrant"
      assert Store.active(me.character_id) == []
      assert type(me, "vagrant confirm") =~ "already"
      assert Store.join(me.character_id, :vagrant, 1) == {:error, :had_it}
    end

    test "is refused to Hardcore in a group with somebody else", %{me: me} do
      friend = another()
      grouped = %{me | group: [me.character_id, friend.character_id]}
      assert type(grouped, "hardcore confirm") =~ "leave your group first"
      join(friend, "hardcore")
      join(grouped, "hardcore")
      # The others with the ruleset hear of it.
      id = friend.character_id
      assert_received {:told, ^id, "Hardcore: welcome " <> _, _}
    end

    test "is refused to a Vagrant in better gear, which is named", %{me: me} do
      worn = fn items -> %{me | worn: fn -> items end} end

      item = %{
        item_id: 1_680,
        slot: 16,
        quality: 4,
        family_id: 2,
        category_id: 0,
        type_id: 0,
        runes: 0
      }

      assert type(worn.([item]), "vagrant confirm") =~
               "Take off first: Crystallized Polyweave Cleaver."

      # What a character is made with may stay on, whatever it is (CharacterCreation 21), but not with runes.
      start = %{item | item_id: 81_344}
      assert type(worn.([%{start | runes: 1}]), "vagrant confirm") =~ "Take off first"
      assert type(worn.([start, %{item | quality: 2}]), "vagrant confirm") =~ "You have taken on"
    end
  end

  describe "Hardcore" do
    test "keeps to its own kind until it falls", %{me: me} do
      friend = join(another(), "hardcore")
      stranger = another()
      join(me, "hardcore")

      assert deal(me, :trade, friend) == :ok
      assert {:deny, _} = deal(me, :trade, stranger)
      assert {:deny, _} = deal(stranger, :mail, me)
      assert {:deny, _} = deal(me, :market)

      die(me)
      assert deal(me, :trade, stranger) == :ok
      assert deal(me, :market) == :ok
      assert {:deny, _} = deal(me, :trade, friend)
    end

    test "ends at a death: written down before it is told, and told to the others", %{me: me} do
      friend = join(another(), "hardcore")
      stranger = another()
      join(me, "hardcore")
      die(me)

      assert %{state: "fallen", ended_level: 12, data: %{"killer" => "Skeech Raider"}} =
               Runs.get(me.character_id, :hardcore)

      {mine, theirs, nobody} = {me.character_id, friend.character_id, stranger.character_id}
      assert_received {:told, ^mine, "Your Hardcore run is over: " <> text, "fallen"}
      assert text =~ "at level 12 to Skeech Raider"
      assert_received {:told, ^theirs, "Hardcore: " <> text, _}
      assert text =~ me.name
      refute_received {:told, ^nobody, _, _}

      # It is over, so the next death says nothing.
      die(me)
      refute_received {:told, ^mine, _, _}
    end

    test "does not end at a death that does not count", %{me: me} do
      join(me, "hardcore")

      for opts <- [[cause: :player], [cause: :stuck], [cause: :gm], [place: :pvp]],
          do: die(me, opts)

      assert state(me, :hardcore) == "active"
    end

    test "is left after a while, and a death before that counts", %{me: me} do
      join(me, "hardcore")

      assert type(%{me | in_combat?: true}, "hardcore leave confirm") =~
               "cannot be left in combat"

      assert type(%{me | dead?: true}, "hardcore leave confirm") =~ "cannot be left in combat"

      assert type(me, "hardcore leave confirm") =~ "in 10 minutes"
      assert Store.active(me.character_id) == [:hardcore]
      # Asking again does not start the time anew.
      %{leave_at: at} = Runs.get(me.character_id, :hardcore)
      type(me, "hardcore leave confirm")
      assert Runs.get(me.character_id, :hardcore).leave_at == at

      die(me)
      assert state(me, :hardcore) == "fallen"
    end

    test "is left when the time is over, also when the server was down then", %{me: me} do
      join(me, "hardcore")
      :ok = stop_supervised(Store)
      run = Runs.get(me.character_id, :hardcore)
      {:ok, _} = Runs.leave_at(run, DateTime.add(DateTime.utc_now(), -5))

      start_supervised!(Store)
      id = me.character_id
      assert_receive {:told, ^id, "You have left Hardcore" <> _, "left"}, 2_000
      assert Store.active(id) == []
      assert state(me, :hardcore) == "left"
    end

    test "is given back by staff only, and only after a fall", %{me: me} do
      join(me, "hardcore")
      staff = another(can?: fn key -> key == "characters.revive" end)
      assert type(staff, "restore #{me.name}") =~ "no Hardcore run that ended in a fall"

      die(me)
      assert type(me, "restore #{me.name}") == "Your account may not do that."
      assert state(me, :hardcore) == "fallen"

      assert type(staff, "restore #{me.name}") =~ "has been given back"
      assert Store.active(me.character_id) == [:hardcore]
      assert type(staff, "restore Nobody Atall") =~ "no character of that name"
    end
  end

  describe "rewards" do
    test "are given once each, as the levels are reached", %{me: me} do
      offer(["hardcore"], %{rewards_hardcore: "10=item:29208;20=title:78,item:77729x2"})
      join(me, "hardcore")
      id = me.character_id

      level_up(me, 9)
      refute_received {:mail, _, _, _}

      level_up(me, 10)
      assert_received {:mail, ^id, "hardcore:10", [{29_208, 1}]}
      assert_received {:told, ^id, "Hardcore, level 10: Tactical Whimfiber Rig." <> _, _}

      level_up(me, 10)
      login(me, 10)
      refute_received {:mail, _, _, _}

      # Two levels at once miss nothing.
      level_up(me, 21)
      assert_received {:mail, ^id, "hardcore:20", [{77_729, 2}]}
      assert_received {:title, ^id, 78}
      assert_received {:told, ^id, "Hardcore, level 20: " <> text, _}
      assert text =~ "the title The Dauntless, 2 x Road Render (Red)."
    end

    test "wait for the next login when they could not be given", %{me: me} do
      join(me, "hardcore")
      :persistent_term.put(:rulesets_test_mail, {:error, :full})
      level_up(me, 10)
      id = me.character_id
      assert_received {:mail, ^id, "hardcore:10", _}

      # Also when the run has ended since: it was earned.
      die(me)
      :persistent_term.put(:rulesets_test_mail, {:ok, :sent})
      login(me, 10)
      assert_received {:mail, ^id, "hardcore:10", _}
      login(me, 10)
      refute_received {:mail, _, _, _}
    end

    test "end with a fall", %{me: me} do
      join(me, "hardcore")
      die(me)
      level_up(me, 20)
      refute_received {:mail, _, _, _}
    end

    test "come with the end of the rules at level 50, and Hardcore goes on", %{me: me} do
      me |> join("slow") |> join("hardcore")
      level_up(me, 50)
      id = me.character_id
      for title <- [178, 78], do: assert_received({:title, ^id, ^title})
      assert_received {:mail, ^id, "slow_and_steady:50", [{53_788, 1}]}
      assert_received {:told, ^id, "Slow & Steady is complete" <> _, _}

      assert state(me, :slow_and_steady) == "finished"
      assert Store.active(id) == [:hardcore]
      assert kill(me).amount == 100
      assert type(me, "") =~ "Slow & Steady (complete)"
    end
  end

  describe "a combination" do
    test "of Hardcore and a Trial of Heroism has gifts of its own, while both last", %{me: me} do
      friend = another()
      join(friend, "trial")
      me |> join("trial") |> join("hardcore")
      for who <- [friend, me], do: level_up(who, 10)
      {id, other} = {me.character_id, friend.character_id}
      assert_received {:mail, ^id, "trial_of_heroism:with:10", [{21_539, 1}]}
      refute_received {:mail, ^other, _, _}

      die(me)
      level_up(me, 48)
      assert_received {:title, ^id, 164}
      refute_received {:mail, ^id, "trial_of_heroism:with:48", _}
      assert state(me, :trial_of_heroism) == "finished"
    end

    test "of Boaring Adventure, Exhaustion and Slow & Steady counts when they are kept to the end",
         %{
           me: me
         } do
      me |> join("exhaustion") |> join("slow") |> join("boaring")
      assert type(me, "boaring") =~ "With Slow & Steady and Exhaustion as well: level 50: "
      # One of them may have been brought to its end before the others.
      :ok = Store.finish(me.character_id, :exhaustion, 50)
      level_up(me, 50)
      id = me.character_id
      assert_received {:mail, ^id, "boaring_adventure:50", [{22_123, 1}]}
      assert_received {:mail, ^id, "boaring_adventure:with:50", [{73_764, 1}]}
    end
  end

  describe "a Boaring Adventure" do
    # A Razorback Cuboar and a Grimtooth Nibbler.
    @cuboar 36_622
    @chompacabra 47_297

    defp hunt(me, creature) do
      award =
        XpAward.new(100, 2,
          source: :kill,
          character_id: me.character_id,
          level: 9,
          creature_id: creature
        )

      Mod.filter(:xp_award, award, ctx()).amount
    end

    test "hunts the beasts of the character's side, also after a restart" do
      for {faction, {cuboar, chompacabra}} <- [{166, {100, 0}}, {167, {0, 100}}] do
        {_account, character} = account_with_character(%{race: 1, faction_id: faction})
        me = character |> caller() |> join("boaring")
        assert {hunt(me, @cuboar), hunt(me, @chompacabra)} == {cuboar, chompacabra}

        :ok = stop_supervised(Store)
        start_supervised!(Store)
        assert {hunt(me, @cuboar), hunt(me, @chompacabra)} == {cuboar, chompacabra}
      end
    end
  end

  describe "a fellowship" do
    defp fellowship(me, line),
      do: "fellowship" |> Mod.command(String.split(line), me) |> Enum.join("\n")

    # The experience of a kill with these characters near.
    defp kill_near(me, near) do
      ids = Enum.map(near, & &1.character_id)

      award =
        XpAward.new(100, 2,
          source: :kill,
          place: :open,
          character_id: me.character_id,
          near: fn -> ids end
        )

      Mod.filter(:xp_award, award, ctx()).amount
    end

    defp with_mates(me, mates) do
      join(me, "together")

      for mate <- mates do
        assert fellowship(me, "invite #{mate.name}") =~ "is asked to join"
        assert fellowship(mate, "accept") =~ "You have joined"
      end
    end

    defp away(who, days) do
      at = DateTime.add(DateTime.utc_now(:second), -days, :day)
      id = who.character_id
      Repo.update_all(from(c in Character, where: c.id == ^id), set: [last_online: at])
    end

    test "gives experience for a kill only with every member near, also after a restart", %{
      me: me
    } do
      {ann, ben, other} = {another(), another(), another()}
      join(me, "together")
      assert fellowship(me, "") =~ "no fellowship yet"
      assert kill_near(me, [ann, ben]) == 0

      assert fellowship(me, "invite #{ann.name}") =~ "5 minutes"
      id = ann.character_id
      assert_received {:told, ^id, text, _}
      assert text =~ "#{me.name} asks you to join a fellowship for life"
      # Nothing has changed for who has not answered.
      assert Store.active(id) == []

      assert fellowship(ann, "accept") =~ "under the rules of Together Forever."
      mine = me.character_id
      joined = "#{ann.name} has joined your fellowship."
      assert_received {:told, ^mine, ^joined, _}
      # Any member may ask while the time to form it lasts.
      fellowship(ann, "invite #{ben.name}")
      fellowship(ben, "accept")

      check = fn ->
        for {who, mates} <- [{me, [ann, ben]}, {ann, [me, ben]}, {ben, [me, ann]}] do
          assert kill_near(who, [other | mates]) == 100
          assert kill_near(who, [other | tl(mates)]) == 0
        end
      end

      check.()
      :ok = stop_supervised(Store)
      start_supervised!(Store)
      check.()

      assert fellowship(ben, "") ==
               "Your fellowship:\n#{me.name}, level 1, founder\n#{ann.name}, level 1\n#{ben.name}, level 1"
    end

    test "shares the rulesets about experience, which the invitation names", %{me: me} do
      friend = another()
      me |> join("slow") |> join("hardcore") |> join("together")
      fellowship(me, "invite #{friend.name}")
      id = friend.character_id
      assert_received {:told, ^id, text, _}
      assert text =~ "the rules of Together Forever and Slow & Steady. "

      fellowship(friend, "accept")
      assert Store.active(id) == [:slow_and_steady, :together_forever]
      assert kill_near(friend, [me]) == 50
    end

    test "is not for everybody, and says why", %{me: me} do
      friend = another()
      ask = fn who -> fellowship(me, "invite #{who.name}") end

      assert ask.(friend) =~ "take on Together Forever"
      assert fellowship(friend, "") =~ "is for characters with the ruleset"
      assert fellowship(friend, "accept") =~ "Nobody has asked you"
      join(me, "together")

      assert fellowship(%{me | level: 4}, "invite #{friend.name}") =~ "up to level 3"
      assert fellowship(me, "invite Nobody Atall") =~ "no character of that name"
      assert ask.(me) =~ "your own fellowship"

      {_account, enemy} = account_with_character(%{race: 1, faction_id: 166})
      assert ask.(caller(enemy)) =~ "of one faction"

      lunatic = join(another(), "lunatic")
      assert ask.(lunatic) =~ "cannot be combined"

      quitter = join(another(), "together")
      type(quitter, "together leave confirm")
      assert ask.(quitter) =~ "can be had once"

      assert ask.(friend) =~ "is asked to join"
      assert ask.(friend) =~ "an invitation to answer first"
      # What holds for everybody who takes on a ruleset holds for who accepts.
      assert fellowship(%{friend | dead?: true}, "accept") =~ "alive and in the world"
      assert fellowship(%{friend | level: 4}, "accept") =~ "up to level 3"
      assert fellowship(friend, "accept") =~ "You have joined"
      assert ask.(friend) =~ "in a fellowship already"

      names = ~w(hardcore slow_and_steady exhaustion trial_of_heroism together_forever)
      offer(names, %{fellowship_size: 2})
      assert ask.(another()) =~ "has room for 2"
    end

    test "is joined as a whole or not at all", %{me: me} do
      {friend, third} = {another(), another()}
      join(me, "slow")
      with_mates(me, [friend])
      fellowship(me, "invite #{third.name}")
      type(me, "together leave confirm")
      assert fellowship(third, "accept") =~ "has no fellowship any more"
      assert {Store.active(third.character_id), Runs.of(third.character_id)} == {[], []}
      # The invitation is used up.
      assert fellowship(third, "accept") =~ "Nobody has asked you"

      # Two who ask each other have one fellowship.
      {ann, ben} = {join(another(), "together"), join(another(), "together")}
      fellowship(ann, "invite #{ben.name}")
      fellowship(ben, "invite #{ann.name}")
      assert fellowship(ann, "accept") =~ "You have joined"
      assert fellowship(ben, "accept") =~ "in a fellowship already"
      assert Store.mates(ann.character_id) == [ben.character_id]
    end

    test "goes on without who leaves or is deleted, and has a founder while it has members", %{
      me: me
    } do
      {ann, ben} = {another(), another()}
      with_mates(me, [ann, ben])
      assert fellowship(me, "leave") =~ "is for good"
      assert Store.mates(me.character_id) != nil
      fellowship(me, "leave confirm")
      assert state(me, :together_forever) == "left"
      id = ben.character_id
      gone = "#{me.name} is no longer in your fellowship."
      assert_received {:told, ^id, ^gone, _}

      assert kill_near(me, []) == 100
      assert kill_near(ann, [ben]) == 100
      assert fellowship(ben, "") =~ "#{ann.name}, level 1, founder"

      event = %CharacterDeleted{character_id: ann.character_id, level: 1}
      {:ok, %{}} = Mod.handle_event(:character_deleted, event, %{})
      assert fellowship(ben, "") =~ "#{ben.name}, level 1, founder"
      # The last one has nobody to wait for.
      assert kill_near(ben, []) == 100
    end

    test "does not wait for a member who stopped playing", %{me: me} do
      {ann, ben} = {another(), another()}
      with_mates(me, [ann, ben])
      away(ann, 13)
      assert fellowship(me, "remove #{ann.name}") =~ "after 14 days away"
      away(ann, 14)
      assert fellowship(ben, "remove #{ann.name}") =~ "Only the founder"
      assert fellowship(another(), "remove #{ann.name}") =~ "no other member"
      assert fellowship(me, "remove #{ann.name}") =~ "is no longer in your fellowship"
      assert state(ann, :together_forever) == "left"
      assert kill_near(me, [ben]) == 100

      # A founder who stays away is removed by any member.
      assert fellowship(ben, "remove #{me.name}") =~ "after 14 days away"
      away(me, 20)
      assert fellowship(ben, "remove #{me.name}") =~ "is no longer in your fellowship"
      assert fellowship(ben, "") =~ "#{ben.name}, level 1, founder"
    end

    test "does not wait for a member who has completed the ruleset", %{me: me} do
      friend = another()
      with_mates(me, [friend])
      assert kill_near(me, []) == 0
      level_up(friend, 50)
      assert state(friend, :together_forever) == "finished"
      id = friend.character_id
      assert_received {:mail, ^id, "together_forever:50", [{77_693, 1}]}
      assert kill_near(me, []) == 100
      assert fellowship(me, "remove #{friend.name}") =~ "days away"
      assert fellowship(friend, "") =~ "#{me.name}, level 1, founder"
    end

    test "can group when one of them has fallen in Hardcore", %{me: me} do
      {friend, other} = {another(), another()}
      for who <- [me, friend, other], do: join(who, "hardcore")
      with_mates(me, [friend])
      die(friend)
      die(other)
      assert {:deny, _} = deal(me, :group, other)
      assert deal(me, :group, friend) == :ok
      assert deal(friend, :group, me) == :ok
      assert {:deny, _} = deal(me, :trade, friend)
      # Also when nothing but the fellowship is left of one of them.
      level_up(friend, 50)
      assert deal(friend, :group, me) == :ok
      assert deal(me, :group, friend) == :ok
    end
  end

  describe "Lunatic" do
    setup %{me: me} do
      offer(["lunatic"], %{lunatic_quests: 2, lunatic_zones: 1})
      join(me, "lunatic")
      :ok
    end

    defp quest(me, id),
      do:
        Mod.handle_event(
          :quest_completed,
          %QuestCompleted{character_id: me.character_id, quest_id: id},
          %{}
        )

    defp explore(me, map),
      do:
        Mod.handle_event(
          :zone_explored,
          %ZoneExplored{character_id: me.character_id, map_zone_id: map},
          %{}
        )

    defp reputation(me, standing) do
      event = %ReputationChanged{
        character_id: me.character_id,
        faction_id: 260,
        amount: 1.0,
        standing: standing,
        from: 9
      }

      Mod.handle_event(:reputation_changed, event, %{})
    end

    test "counts different quests", %{me: me} do
      id = me.character_id
      quest(me, 6_167)
      quest(me, 6_167)
      refute_received {:mail, _, _, _}
      assert type(me, "lunatic") =~ "quests completed 1 of 2"

      quest(me, 6_168)
      assert_received {:mail, ^id, "lunatic:quests", [{73_764, 1}]}
      quest(me, 6_169)
      refute_received {:mail, _, _, _}
      assert type(me, "lunatic") =~ "quests completed 2 of 2"
    end

    test "counts the zones of the open world", %{me: me} do
      explore(me, @starting_map)
      refute_received {:title, _, _}
      explore(me, @galeras_map)
      assert_received {:title, _, 369}
    end

    test "asks for the highest standing", %{me: me} do
      reputation(me, 9)
      refute_received {:mail, _, _, _}
      reputation(me, 10)
      assert_received {:mail, _, "lunatic:reputation", _}
    end

    test "counts nothing for others, and nothing once it is left", %{me: me} do
      for id <- 1..3, do: quest(another(), id)
      type(me, "lunatic leave confirm")
      for id <- 1..3, do: quest(me, id)
      refute_received {:mail, _, _, _}
    end
  end

  describe "the leaderboard" do
    defp at_level(me, level) do
      Repo.update_all(from(c in Character, where: c.id == ^me.character_id), set: [level: level])
      me
    end

    test "lists only those who said yes, the highest level first", %{me: me} do
      [low, high, silent] = for _ <- 1..3, do: join(another(), "hardcore")
      join(me, "hardcore")
      assert type(me, "hardcore top") =~ "Nobody is listed"

      for {who, level} <- [{low, 4}, {high, 30}, {silent, 40}, {me, 20}], do: at_level(who, level)
      for who <- [low, high, me], do: type(who, "public on")
      die(me)

      assert ["Hardcore:", first, second, third] = String.split(type(me, "hardcore top"), "\n")
      assert first == "1. #{high.name}, level 30"
      assert second == "2. #{me.name} fell at level 12 to Skeech Raider"
      assert third == "3. #{low.name}, level 4"

      assert type(me, "public off") =~ "off every leaderboard"
      refute type(low, "hardcore top") =~ me.name
      assert type(me, "public") =~ "not listed"
    end

    test "forgets a deleted character, and its runs end", %{me: me} do
      me |> join("hardcore") |> type("public on")
      event = %CharacterDeleted{character_id: me.character_id, level: 7}
      {:ok, %{}} = Mod.handle_event(:character_deleted, event, %{})

      assert Store.active(me.character_id) == []
      assert %{state: "left", ended_level: 7} = Runs.get(me.character_id, :hardcore)
      refute Runs.listed?(me.character_id)
    end
  end

  test "a character is reminded of its rules at login", %{me: me} do
    login(me, 1)
    refute_received {:told, _, _, _}
    me |> join("hardcore") |> join("exhaustion") |> login(2)
    id = me.character_id
    assert_received {:told, ^id, "Your rulesets: Hardcore, Exhaustion." <> _, _}
  end
end
