defmodule BezgelorWorld.Spell.SpellLifecycleTest do
  @moduledoc """
  A cast's packets from the client's point of view (docs/research/2026-10-14-spell-lifecycle.md):
  ServerSpellConfirmCast for the player's own press (#393), ServerSpellFinish once a single
  cast has nothing left to do (#392), and the TargetInfo flags the client plays hit visuals
  for (#394).
  """
  use ExUnit.Case, async: true

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Spell.Caster

  # Warrior: Kick (Spell4Base 38017, instant), Relentless Strikes (18309 -> Spell4 32078, a
  # threshold spell), Leap's jump 43051 (ForcedMove 500 ms, landing Proxy at 700 ms).
  @kick 38017
  @relentless_strikes 18309
  @unit %{guid: 0x2000_0001, position: {1.0, 2.0, 3.0}, rotation: {1.5, 0.0, 0.0}, type: :player}

  defp ops(actions), do: Enum.map(actions, &elem(&1, 1))

  defp start(actions) do
    [cast_id] = for {:schedule, _, id} <- actions, do: id
    cast_id
  end

  describe "ServerSpellConfirmCast (#393)" do
    test "a press from ClientCastSpell is confirmed to the caster and started for everyone else" do
      request = %{spell4_base_id: @kick, client_cast_id: 77, confirm_cast: true}
      {_caster, actions} = Caster.cast(Caster.new(), request, @unit, 1_000)
      cast_id = start(actions)

      assert [{:to_caster, :server_spell_confirm_cast, confirm}, {:to_others, :server_spell_start, start} | _] = actions

      r = PacketReader.new(confirm)
      {:ok, 77, r} = PacketReader.read_uint32(r)
      {:ok, ^cast_id, r} = PacketReader.read_uint32(r)
      # The primary target, as ServerSpellStart names it for a player's cast (the caster).
      {:ok, 0x2000_0001, _r} = PacketReader.read_uint32(r)
      assert <<^cast_id::little-32, _::binary>> = start
    end

    test "casts the client didn't predict keep ServerSpellStart" do
      for request <- [
            # no client id (ClientCastSpellContinuous), or not from the handler
            %{spell4_base_id: @kick, client_cast_id: 0, confirm_cast: true},
            %{spell4_base_id: @kick, client_cast_id: 5},
            # a proxy, a named spell the handler did not mark (an item's, a threshold tap's).
            # (ClientCastObjectiveAbility's press names its spell and is confirmed:
            # test/spell/ground_target_test.exs.)
            %{spell4_base_id: @kick, client_cast_id: 5, confirm_cast: true, user_initiated: false},
            %{spell4_id: 58591, client_cast_id: 5}
          ] do
        {_caster, actions} = Caster.cast(Caster.new(), request, @unit, 1_000)
        assert [{:to_all, :server_spell_start, _} | _] = actions, inspect(request)
        refute :server_spell_confirm_cast in ops(actions)
      end
    end

    test "a press queued behind the global cooldown is confirmed when it is cast" do
      {caster, _} = Caster.cast(Caster.new(), %{spell4_base_id: @relentless_strikes, client_cast_id: 1, confirm_cast: true}, @unit, 1_000)
      # Close Relentless Strikes' window so the next press is a fresh first press.
      {caster, _} = Caster.threshold_expired(caster, 32078, 1_000 + 5_000)
      caster = %{caster | global_cooldowns: %{0 => 9_000}}

      {caster, actions} =
        Caster.cast(caster, %{spell4_base_id: @relentless_strikes, client_cast_id: 2, confirm_cast: true}, @unit, 8_000)

      assert [{:schedule_queued, _, 0}] = actions
      {_caster, actions} = Caster.cast_queued(caster, 0, @unit, 9_000)

      # (The first press's threshold opener is still pending - this test never
      # executes it - but a RapidTap press belongs to its spell, never refused
      # as a re-press.)
      assert [{:to_caster, :server_spell_confirm_cast, <<2::little-32, _::binary>>} | _] = actions
    end
  end

  describe "ServerSpellFinish (#392)" do
    test "an instant hit finishes when its hit lands (Kick: its Go at once, the hit 166 ms later)" do
      {caster, actions} = Caster.cast(Caster.new(), %{spell4_base_id: @kick}, @unit, 1_000)
      cast_id = start(actions)
      {caster, actions} = Caster.execute(caster, cast_id, @unit, 1_000)

      # A player's Go no longer waits for Kick's 166 ms delayTime; the Finish waits for the hit.
      assert {:schedule_finish, 166, ^cast_id} = List.last(actions)
      assert %{^cast_id => %{due: false, aura_targets: []}} = Caster.finishing(caster)

      {caster, actions} = Caster.finish_due(caster, cast_id, fn _ -> flunk("no auras to look up") end, 1_000)
      assert [{:to_all, :server_spell_finish, <<^cast_id::little-32>>}] = actions
      assert Caster.finishing(caster) == %{}

      # A second timer for it does nothing.
      assert {_, []} = Caster.finish_due(caster, cast_id, fn _ -> :none end, 1_000)
    end

    # "Polymorph to splorg" (47545): its Disguise row comes 500 ms late, and here it is the only aura that lands. A combat
    # polymorph's look is not sent early (`AuraEffects.combat_polymorph?/1`): its flash plays first.
    test "a cast whose look comes late waits for it to land, and then for the look" do
      unit = Map.put(@unit, :entity_type, 20)
      request = %{spell4_id: 47_545, user_initiated: false}
      {caster, actions} = Caster.cast(Caster.new(), request, unit, 1_000)
      cast_id = start(actions)
      {caster, actions} = Caster.execute(caster, cast_id, unit, 1_000)

      assert [{500, %{cast_id: ^cast_id, disguise: 32_327}}] =
               for({:impact, ms, _, [{:apply_aura, _, aura}], _} <- actions, do: {ms, aura})

      # A tenth of a second after the look has landed, so that the Finish finds it on its unit.
      assert {:schedule_finish, 600, ^cast_id} = List.last(actions)
      assert %{^cast_id => %{aura_targets: targets}} = Caster.finishing(caster)
      assert targets == [unit.guid]
    end

    # Clone Blackheart Detonator (32888): the look's row is 4 s late, less the 0.8 s the client takes to show it.
    test "a look is sent early enough to be there when its row is due" do
      unit = Map.put(@unit, :entity_type, 20)
      {caster, actions} = Caster.cast(Caster.new(), %{spell4_id: 32_888, user_initiated: false}, unit, 1_000)
      {_caster, actions} = Caster.execute(caster, start(actions), unit, 1_000)

      assert [{3_200, 28_343}] =
               for({:impact, ms, _, [{:apply_aura, _, aura}], _} <- actions, do: {ms, aura.disguise})
    end

    test "a cast whose aura is still on a unit waits for it; one until removed is re-checked" do
      caster = %{Caster.new() | finishing: %{9 => %{due: false, held: false, children: 0, parent: nil, aura_targets: [42]}}}

      assert {^caster, [{:schedule_finish, 2_100, 9}]} = Caster.finish_due(caster, 9, fn [42] -> {:until, 3_000} end, 1_000)
      assert {^caster, [{:schedule_finish, 30_000, 9}]} = Caster.finish_due(caster, 9, fn [42] -> :indefinite end, 1_000)

      assert {%{finishing: finishing}, [{:to_all, :server_spell_finish, _}]} =
               Caster.finish_due(caster, 9, fn [42] -> :none end, 1_000)

      assert finishing == %{}
    end

    test "the finish timer cannot release a cast before its last impact result" do
      entry = %{
        due: false,
        held: false,
        children: 0,
        parent: nil,
        aura_targets: [],
        impact_results: 2
      }

      caster = %{Caster.new() | finishing: %{9 => entry}}

      assert {caster, []} = Caster.finish_due(caster, 9, fn _ -> :none end, 1_000)
      assert {caster, []} = Caster.finish_impact_result(caster, 9)

      assert {caster, [{:to_all, :server_spell_finish, <<9::little-32>>}]} =
               Caster.finish_impact_result(caster, 9)

      assert Caster.finishing(caster) == %{}
    end

    test "Leap's jump stays until its landing is cast; the press and the landing finish at once" do
      {:ok, jump} = BezgelorData.Store.get(:spells, 43051)
      {:ok, press} = BezgelorData.Store.get(:spells, 32128)
      {:ok, landing} = BezgelorData.Store.get(:spells, 43046)

      assert Caster.finish_hold(jump) == 700
      assert Caster.finish_hold(press) == 0
      assert Caster.finish_hold(landing) == 0
    end

    test "Web Slinging ends as the player takes off, not with its flight" do
      {:ok, web_slinging} = BezgelorData.Store.get(:spells, 61_382)
      assert Caster.finish_hold(web_slinging) == 0
    end

    test "a Land Mine's cast ends as the mine leaves, not with the flight of whom it threw" do
      {:ok, land_mine} = BezgelorData.Store.get(:spells, 39_279)
      assert Caster.finish_hold(land_mine) == 900
    end

    test "a cast waits for the casts it proxied: Leap's chain finishes after the landing, last first" do
      none = fn _ -> :none end
      {caster, actions} = Caster.cast(Caster.new(), %{spell4_base_id: 18_359}, @unit, 0)
      leap = start(actions)

      # 32128 proxies the jump at once: it waits for it.
      {caster, actions} = Caster.execute(caster, leap, @unit, 0)
      [jump] = for {:schedule, _, id} <- actions, do: id
      {caster, []} = Caster.finish_due(caster, leap, none, 0)

      # The jump proxies the landing 700 ms later (a delayed cast): it waits for it too.
      {caster, actions} = Caster.execute(caster, jump, @unit, 0)
      assert [{:delayed_cast, 700, landing_request}] = for({:delayed_cast, _, _} = a <- actions, do: a)
      assert {:schedule_finish, 700, ^jump} = List.last(actions)
      {caster, []} = Caster.finish_due(caster, jump, none, 700)

      # The landing and whatever it proxies run; each Finish releases the one before it.
      {caster, actions} = Caster.cast(caster, landing_request, @unit, 700)
      landing = start(actions)
      {caster, finished} = run_out(caster, landing, 700, [])

      assert Enum.take(finished, -3) == [landing, jump, leap]
      assert Caster.finishing(caster) == %{}
    end

    test "a threshold spell's first cast waits for its window to close" do
      {caster, actions} = Caster.cast(Caster.new(), %{spell4_base_id: @relentless_strikes}, @unit, 1_000)
      cast_id = start(actions)
      assert :server_spell_threshold_start in ops(actions)

      # It runs, and so does the strike it proxies (70033), which finishes; 32078 stays.
      {caster, finished} = run_out(caster, cast_id, 1_000, [])
      refute cast_id in finished
      assert [_strike] = finished
      assert %{^cast_id => %{due: true, held: true, children: 0}} = Caster.finishing(caster)

      # The window runs out (4 s): ThresholdClear, then the Finish of the cast that opened it.
      {caster, actions} = Caster.threshold_expired(caster, 32078, 5_100)
      assert :server_spell_threshold_clear in ops(actions)
      assert {:to_all, :server_spell_finish, <<^cast_id::little-32>>} = List.last(actions)
      assert Caster.finishing(caster) == %{}
    end

    test "a cast cancelled before it ran is forgotten when its window closes" do
      {caster, actions} = Caster.cast(Caster.new(), %{spell4_base_id: @relentless_strikes}, @unit, 1_000)
      cast_id = start(actions)
      {caster, _} = Caster.stop(caster, cast_id)
      {caster, actions} = Caster.threshold_expired(caster, 32078, 5_100)
      refute :server_spell_finish in ops(actions)
      assert Caster.finishing(caster) == %{}
    end
  end

  # Execute `cast_id` and every cast it starts, firing their finish timers (no auras); the
  # cast ids in the order their ServerSpellFinish went out. A proxy that waits
  # (`{:delayed_cast, ms, request}`: a player's after the effect delay its early Go skipped, or
  # Leap's landing) is cast as if its time had come.
  defp run_out(caster, cast_id, now, finished) do
    {caster, actions} = Caster.execute(caster, cast_id, @unit, now)

    {caster, started} =
      Enum.reduce(for({:delayed_cast, _ms, request} <- actions, do: request), {caster, []}, fn
        request, {caster, acc} ->
          {caster, started} = Caster.cast(caster, request, @unit, now)
          {caster, acc ++ started}
      end)

    children = for {:schedule, _, id} <- actions ++ started, do: id

    {caster, finished} =
      Enum.reduce(children, {caster, finished ++ finishes(actions)}, fn id, {caster, finished} ->
        run_out(caster, id, now, finished)
      end)

    {caster, actions} = Caster.finish_due(caster, cast_id, fn _ -> :none end, now)
    {caster, finished ++ finishes(actions)}
  end

  defp finishes(actions), do: for({:to_all, :server_spell_finish, <<id::little-32>>} <- actions, do: id)

  describe "TargetInfo flags (#394)" do
    test "units the spell targets get 0x4; the caster only when it is the target" do
      target = %{flags: 2, unit: %{guid: 7}}
      telegraph = %{flags: 4, unit: %{guid: 8}}
      caster = %{flags: 1, unit: %{guid: 1}}
      self_or_ally = %{flags: 3, unit: %{guid: 1}}

      assert Caster.target_info_flags(target, 1, false) == 6
      assert Caster.target_info_flags(telegraph, 1, false) == 4
      assert Caster.target_info_flags(caster, 1, false) == 1
      assert Caster.target_info_flags(caster, 1, true) == 7
      assert Caster.target_info_flags(self_or_ally, 1, false) == 7
    end

    test "a primary target the cast's telegraph did not take keeps its own flags (#1622)" do
      assert Caster.target_info_flags(%{flags: 2, unit: %{guid: 7}, not_hit: true}, 1, false) == 2
    end

    test "a caster primary only because the press named it plays no hit reactions (reports 27, 28)" do
      # The client names its own guid on a Discharge or Charged Shot at a mob; the
      # primary flag selects the caster's rows but stays off the wire.
      self_named = %{flags: 3, unit: %{guid: 1}, self_named: true}
      assert Caster.target_info_flags(self_named, 1, false) == 1
      # A spell whose every row aims at the caster still plays them.
      assert Caster.target_info_flags(self_named, 1, true) == 7
    end
  end
end
