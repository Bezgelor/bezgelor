defmodule BezgelorWorld.Housing.LoppSnowFlowTest do
  @moduledoc """
  The plugs of `LoppSnowTest` through the real residence zone instance (#1020): who is there for whom, the questions that
  send them away and call them back, the dream, and the snowballs.
  """
  use BezgelorWorld.Test.PlugHome

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorDb.Housing, as: Db
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Progress
  alias BezgelorWorld.Progress.PlayerCache
  alias BezgelorWorld.Scripts.Housing.{LoppTreasureParadise, SnowBallBarrage, SnowMansLand}
  alias BezgelorWorld.Zone.Instance

  @plot 1
  @other_plot 6

  # The entities of a script's members on the plot of `home` (none for one that is away).
  defp there(home, script, who) do
    %{places: places, plug: plug, anchor: anchor, kind: kind} = script.crew()
    {creature_id, offset, _, _} = Map.fetch!(places, who)
    at = BezgelorWorld.Scripts.Housing.PlugUnits.place(node(home, anchor), plug, kind, offset)

    home.key
    |> Instance.creatures_in_range(at, 1.0)
    |> Enum.filter(&(&1.entity.creature_id == creature_id and &1.ai.state != :dead))
    |> Enum.map(& &1.entity)
  end

  defp members(home, script),
    do: for({who, _} <- script.crew().places, there(home, script, who) != [], do: who)

  defp wait_for(home, script, members) do
    members = Enum.sort(members)
    wait_until(fn -> Enum.sort(members(home, script)) == members end, 6_000)
  end

  defp plushie(home, script), do: hd(there(home, script, :plushie))

  # Does the client of `player` have none of the units?
  defp unseen?(home, player, units) do
    hidden = :sys.get_state(home.pid).player_info[player][:script_hidden] || MapSet.new()
    Enum.map(units, &MapSet.member?(hidden, &1.guid)) |> Enum.uniq()
  end

  defp earned?(id, achievement), do: achievement in PlayerCache.get(id).achievements

  # A second player of the owner's faction, who is nothing in the residence but a visitor.
  defp visitor(home, position) do
    {_account, character} = account_with_character(%{level: 14, world_id: 625})

    entity = %Entity{
      guid: EntityId.player(character.id),
      type: :player,
      name: character.name,
      level: character.level,
      position: position,
      rotation: {0.0, 0.0, 0.0},
      health: 600,
      max_health: 600
    }

    client = spawn_link(fn -> Process.sleep(:infinity) end)
    {:ok, _tracker} = Progress.start_tracker(client, character)
    on_exit(fn -> Progress.stop(character.id) end)
    :ok = Instance.enter(home.key, entity, character, client)
    entity.guid
  end

  defp plus({x, y, z}, {dx, dy, dz}), do: {x + dx, y + dy, z + dz}

  describe "the Lopp Treasure Paradise" do
    @wheelbarrow 71_410
    @hookah 71_425
    @party_crasher 6_212
    @shiny_vision 6_213

    defp paradise(state, owner), do: state |> at_home(owner) |> build(535, 2, @plot)

    test "the owner sends the Lopps away, which is Party Crasher, and calls them back; all go with the plug",
         %{owner: owner, state: state} do
      home = paradise(state, owner)
      plain = LoppTreasureParadise.members(false, false)
      wait_for(home, LoppTreasureParadise, plain)
      wheelbarrow = node(home, @wheelbarrow)
      assert %{active_prop_id: 7_030_118, socket_id: socket} = packet(home, wheelbarrow.guid)
      assert socket == socket(home, owner)

      answer(home, wheelbarrow, 0)
      trigger(home, "LoppTreasureParadise", :on_timer, [:look, nil])
      assert length(members(home, LoppTreasureParadise)) == 10
      refute earned?(owner.id, @party_crasher)

      answer(home, wheelbarrow, 1)
      wait_for(home, LoppTreasureParadise, [:plushie])
      wait_until(fn -> earned?(owner.id, @party_crasher) end, 3_000)
      %{id: rid} = Db.get_by_owner(owner.id)
      assert %{"1:paradise" => [1]} = Db.load(rid).garden

      plushie = plushie(home, LoppTreasureParadise)

      # The client offers it to the owner and the neighbours, and knows the residence by the plot's socket.
      assert packet(home, plushie.guid).socket_id == socket
      answer(home, plushie, 1)
      wait_for(home, LoppTreasureParadise, plain)
      refute Map.has_key?(Db.load(rid).garden, "1:paradise")

      unplug(home)
      wait_until(fn -> count(home, 71_392) == 0 and count(home, 71_432) == 0 end, 6_000)
    end

    test "who uses the Hookah sees the Lopps in gold, alone, until they use it again", %{
      owner: owner,
      state: state
    } do
      home = paradise(state, owner)
      wait_for(home, LoppTreasureParadise, LoppTreasureParadise.members(false, false))
      hookah = node(home, @hookah)
      visitor = visitor(home, plus(hookah.position, {4.0, 0.0, 0.0}))

      of = fn look ->
        for {{^look, _} = who, _} <- LoppTreasureParadise.crew().places,
            unit <- there(home, LoppTreasureParadise, who),
            do: unit
      end

      use_unit(home, hookah)
      wait_until(fn -> length(of.(:golden)) == 10 end, 5_000)
      wait_until(fn -> earned?(owner.id, @shiny_vision) end, 3_000)

      # {the plain ones are out of view, the golden ones are}
      view = fn player ->
        {unseen?(home, player, of.(:plain)), unseen?(home, player, of.(:golden))}
      end

      wait_until(fn -> view.(home.player) == {[true], [false]} end, 3_000)
      wait_until(fn -> view.(visitor) == {[false], [true]} end, 3_000)
      wait_until(fn -> has?(home, 81_979) end, 3_000)

      # (the first one's global cooldown over)
      Process.sleep(1_600)
      use_unit(home, hookah)
      wait_until(fn -> of.(:golden) == [] end, 5_000)
      assert unseen?(home, home.player, of.(:plain)) == [false]
      wait_until(fn -> not has?(home, 81_979) end, 5_000)

      # The dream does not wait for a dreamer who has left.
      Process.sleep(1_600)
      use_unit(home, hookah)
      wait_until(fn -> length(of.(:golden)) == 10 end, 5_000)
      {:ok, _} = Instance.leave(home.key, home.player)
      wait_until(fn -> of.(:golden) == [] end, 5_000)
      assert unseen?(home, visitor, of.(:plain)) == [false]
    end

    test "with two of them, each Plushie calls back its own Lopps", %{owner: owner, state: state} do
      first = paradise(state, owner)
      second = build(first, 535, 2, @other_plot)
      plain = LoppTreasureParadise.members(false, false)

      for home <- [first, second] do
        wait_for(home, LoppTreasureParadise, plain)
        answer(home, node(home, @wheelbarrow), 1)
        wait_for(home, LoppTreasureParadise, [:plushie])
        Process.sleep(1_600)
      end

      %{id: rid} = Db.get_by_owner(owner.id)
      assert %{"1:paradise" => [1], "6:paradise" => [1]} = Db.load(rid).garden
      answer(second, plushie(second, LoppTreasureParadise), 1)
      wait_for(second, LoppTreasureParadise, plain)
      assert members(first, LoppTreasureParadise) == [:plushie]
      assert %{"1:paradise" => [1]} = garden = Db.load(rid).garden
      refute Map.has_key?(garden, "6:paradise")
    end
  end

  describe "Snow Man's Land" do
    @shovel 73_127
    @vandal 73_132

    defp snow(state, owner), do: state |> at_home(owner) |> build(547, 1, @plot)
    defp bar, do: SnowMansLand.spells().bar
    defp middle(home), do: plus(node(home, @shovel).position, {0.0, 0.0, -1.0})

    # The slot of the bar that takes the action bar's place.
    @bar_slot 0

    # The bars the client was sent since the last look, `{slot, set}` each (set 0 takes it away).
    defp bars_shown do
      receive do
        {:"$gen_cast", {:send_packet, :server_show_action_bar, bin}} ->
          r = PacketReader.new(bin)
          {:ok, slot, r} = PacketReader.read_bits(r, 4)
          {:ok, set, _} = PacketReader.read_bits(r, 14)
          [{slot, set} | bars_shown()]
      after
        0 -> []
      end
    end

    # The barrage's button, pressed at `from` with the face to `at` until `landed` (it is ready again after 5 s, and a
    # Vandal can deflect one).
    defp throw_snow(home, {x, _, z} = from, {tx, _, tz}, landed, timeout \\ 15_000) do
      Instance.player_moved(home.key, home.player, from, {:math.atan2(x - tx, z - tz), 0.0, 0.0})

      wait_until(
        fn ->
          Instance.bar_button(home.key, home.player, %{
            set: 0,
            index: 0,
            target: 0,
            position: nil,
            client_cast_id: System.unique_integer([:positive])
          })

          Process.sleep(300)
          landed.()
        end,
        timeout
      )
    end

    # The casts whose snowball lies on `player`, and whether they have `spell`.
    defp snowed(home, player) do
      auras = :sys.get_state(home.pid).player_info[player][:auras] || %{}
      for {_, %{cc_state: 8, spell4_id: 84_032, cast_id: cast}} <- auras, do: cast
    end

    defp holds?(home, player, spell) do
      auras = :sys.get_state(home.pid).player_info[player][:auras] || %{}
      Enum.any?(auras, fn {_, aura} -> aura.spell4_id == spell end)
    end

    defp down?(home, guid) do
      auras = (Instance.get_creature(home.key, guid) || %{})[:auras] || %{}

      Enum.any?(auras, fn {_, aura} ->
        {aura.spell4_id, Map.get(aura, :cc_state)} == {84_032, 8}
      end)
    end

    defp down(home),
      do: for(unit <- units(home, @vandal), down?(home, unit.entity.guid), do: unit)

    test "who comes among the forts gets the bar, once, and gives it back when they go or the plug does",
         %{owner: owner, state: state} do
      home = snow(state, owner)
      middle = middle(home)
      far = plus(middle, {0.0, 0.0, 60.0})
      look = fn -> trigger(home, "SnowMansLand", :on_timer, [:look, nil]) end

      go(home, far)
      look.()
      wait_until(fn -> not has?(home, bar()) end, 3_000)

      go(home, middle)
      wait_until(fn -> has?(home, bar()) end, 3_000)

      # Who takes it off goes without until they come again.
      {_, %{cast_id: cast}} =
        Enum.find(:sys.get_state(home.pid).player_info[home.player].auras, fn {_, a} ->
          a.spell4_id == bar()
        end)

      Instance.cancel_effect(home.key, home.player, cast)
      wait_until(fn -> not has?(home, bar()) end, 3_000)
      look.()
      look.()
      refute has?(home, bar())

      go(home, far)
      look.()
      go(home, middle)
      wait_until(fn -> has?(home, bar()) end, 3_000)
      go(home, far)
      wait_until(fn -> not has?(home, bar()) end, 3_000)

      go(home, middle)
      wait_until(fn -> has?(home, bar()) end, 3_000)
      unplug(home)
      wait_until(fn -> not has?(home, bar()) and count(home, @vandal) == 0 end, 6_000)
    end

    test "who leaves home with the bar up has it taken from their client, and gets it again on coming back",
         %{
           owner: owner,
           state: state
         } do
      home = snow(state, owner)
      go(home, middle(home))
      wait_until(fn -> has?(home, bar()) end, 3_000)
      assert Enum.any?(bars_shown(), &match?({@bar_slot, set} when set > 0, &1))

      {:ok, entity} = Instance.leave(home.key, home.player)
      assert List.last(for {@bar_slot, set} <- bars_shown(), do: set) == 0

      # At once, before the script has looked who is there.
      :ok = Instance.enter(home.key, entity, owner, self())
      wait_until(fn -> has?(home, bar()) end, 3_000)
    end

    test "a barrage knocks down the Vandals and players in its lane; three with one is the Triple-Scoop Special",
         %{owner: owner, state: state} do
      home = snow(state, owner)
      wait_for(home, SnowMansLand, SnowMansLand.members(false))
      {scoop, 3} = SnowBallBarrage.achievement()
      at = fn who -> hd(there(home, SnowMansLand, who)).position end
      [a, b, c] = Enum.map([:exile_1, :exile_2, :exile_3], at)

      # Across the line: the one in the middle and a visitor behind it.
      {ax, ay, az} = a
      {cx, _, cz} = c
      {bx, _, bz} = b
      {ux, uz} = {(cx - ax) / 7.8, (cz - az) / 7.8}
      visitor = visitor(home, {bx - 4 * uz, ay, bz + 4 * ux})
      from = {bx + 4 * uz, ay, bz - 4 * ux}
      go(home, from)
      wait_until(fn -> has?(home, bar()) and holds?(home, visitor, bar()) end, 3_000)

      # The Knockdown that is on the visitor, by its spell.
      thrown = fn ->
        auras = :sys.get_state(home.pid).player_info[visitor][:auras] || %{}
        for {_, %{cc_state: 8, spell4_id: spell}} <- auras, do: spell
      end

      throw_snow(home, from, b, fn -> thrown.() == [84_032] and length(down(home)) == 1 end)
      refute earned?(owner.id, scoop)

      # Along the line, from 3 m behind its end.
      wait_until(fn -> down(home) == [] end, 6_000)
      from = {ax - 3 * ux, ay, az - 3 * uz}
      throw_snow(home, from, c, fn -> length(down(home)) == 3 end)
      wait_until(fn -> earned?(owner.id, scoop) end, 3_000)
    end

    test "a snowball flies on to nobody beyond the forts, and who was hit has 10 s of rest", %{
      owner: owner,
      state: state
    } do
      home = snow(state, owner)
      # One lane, away from the Vandals: the thrower, a player among the forts and one beyond them.
      spot = fn z -> plus(middle(home), {-8.0, 0.0, z}) end
      inside = visitor(home, spot.(26.0))
      beyond = visitor(home, spot.(34.0))
      go(home, spot.(22.0))
      wait_until(fn -> has?(home, bar()) and holds?(home, inside, bar()) end, 5_000)
      refute holds?(home, beyond, bar())

      throw_snow(home, spot.(22.0), spot.(34.0), fn -> snowed(home, inside) != [] end)
      hit = System.monotonic_time(:millisecond)
      [first] = snowed(home, inside)
      assert snowed(home, beyond) == []

      # The barrage is ready again after 5 s, and is thrown all the time.
      again = fn -> snowed(home, inside) -- [first] != [] end
      throw_snow(home, spot.(22.0), spot.(34.0), again, 30_000)
      # (each look at it is up to half a second late)
      assert System.monotonic_time(:millisecond) - hit > 9_000
      assert snowed(home, beyond) == []
    end

    test "the owner evicts the Vandals and calls them back; nobody else can", %{
      owner: owner,
      state: state
    } do
      home = snow(state, owner)
      vandals = SnowMansLand.members(false)
      wait_for(home, SnowMansLand, vandals)
      shovel = node(home, @shovel)
      visitor = visitor(home, shovel.position)

      # A visitor's yes, which the client never sends (it does not show them the Shovel).
      trigger(home, "SnowMansLand", :on_interaction_answer, [
        visitor,
        SnowMansLand.spells().evict,
        :succeeded
      ])

      trigger(home, "SnowMansLand", :on_timer, [:look, nil])
      assert Enum.sort(members(home, SnowMansLand)) == Enum.sort(vandals)

      answer(home, shovel, 1)
      wait_for(home, SnowMansLand, [:plushie])
      %{id: rid} = Db.get_by_owner(owner.id)
      assert %{"1:vandals" => [1]} = Db.load(rid).garden

      Process.sleep(1_600)
      answer(home, plushie(home, SnowMansLand), 1)
      wait_for(home, SnowMansLand, vandals)
      refute Map.has_key?(Db.load(rid).garden, "1:vandals")
    end
  end
end
