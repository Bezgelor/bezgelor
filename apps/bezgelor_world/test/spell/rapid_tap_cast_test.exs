defmodule BezgelorWorld.Spell.RapidTapCastTest do
  @moduledoc """
  The next tap of a RapidTap ability waits until the shot before it has been cast, in both ways the client
  sends a press: a ClientCastSpell per tap, or a ClientCastSpellContinuous as the key goes down and up (the
  zone repeats a held key). True Shot is the one playable ability whose cast bar (2000 ms, surged 1300)
  outlasts its global cooldown (1000 ms): its second shot started inside the first and both landed together.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorCore.AI
  alias BezgelorData.Store
  alias BezgelorProtocol.Handler.CastSpellHandler
  alias BezgelorProtocol.PacketReader
  alias BezgelorProtocol.Packets.World.ClientRequestActionSetChanges
  alias BezgelorWorld.Ability.{Persistence, Wallet}
  alias BezgelorWorld.Spell.{CastMethod, Caster}
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 180_000

  @id 7_801
  @pos {1000.0, 10.0, 1000.0}
  @health 50_000_000

  @true_shot 21_650
  @quick_draw 27_638
  @psychic_frenzy 21_613
  @void_slip 37_920
  @spell_surge_buff 47_439

  # The shots of a volley by the ability's tier index (one more than the tier shown), and their cast bars.
  @plain %{
    1 => [{36_052, 2_000}, {36_053, 1_000}, {36_055, 500}],
    5 => [{49_081, 2_000}, {49_090, 1_000}, {49_108, 500}],
    9 => [{49_085, 2_000}, {49_094, 1_000}, {49_112, 500}, {70_845, 250}]
  }
  @surged %{
    1 => [{36_085, 1_300}, {36_054, 650}, {36_089, 333}],
    9 => [{49_122, 1_300}, {49_103, 650}, {49_132, 333}, {70_844, 250}]
  }

  @already_casting 0x0D
  @interrupted 0x0A

  # The classes' ids in Spell4Base.
  @classes [1, 2, 3, 4, 5, 7]

  setup tags do
    previous = Application.fetch_env(:bezgelor_world, :ability_store)
    Application.put_env(:bezgelor_world, :ability_store, :memory)
    Persistence.reset(@id)
    Wallet.set_memory(@id, 0)

    on_exit(fn ->
      Persistence.reset(@id)

      case previous do
        {:ok, value} -> Application.put_env(:bezgelor_world, :ability_store, value)
        :error -> Application.delete_env(:bezgelor_world, :ability_store)
      end
    end)

    packet_log()
    {zone, world_id} = start_zone()
    player = enter_player(zone, @id, class: Map.get(tags, :class, 7), level: 50, position: @pos, health: 1_000_000)
    creature = spawn_creature(world_id, ahead(@pos, 0.0, 4.0), health: @health, level: 50, luck: false)
    view(creature, zone_state(zone).player_info[player].connection)
    Instance.set_target(zone, player, creature)
    {:ok, zone: zone, player: player, creature: creature}
  end

  describe "True Shot, one shot after another" do
    for {tier, shots} <- @plain do
      test "tier index #{tier}, a tap per shot", ctx do
        equip(ctx, @true_shot, unquote(tier))
        assert_volley(tapped(ctx, unquote(Macro.escape(shots))), unquote(Macro.escape(shots)))
      end

      test "tier index #{tier}, the key held", ctx do
        equip(ctx, @true_shot, unquote(tier))
        shots = unquote(Macro.escape(shots))
        key(ctx, :down)
        seen = watch(total(shots) + 400)
        key(ctx, :up)
        assert_volley(seen, shots)
      end
    end

    # With "Hold down a key to continuously cast an ability" on, each tap is a press and a release, sent
    # without the client's own check.
    test "the key tapped five times a second with the hold option on", ctx do
      equip(ctx, @true_shot, 9)
      shots = @plain[9]
      parent = self()

      tapper =
        spawn_link(fn ->
          for _ <- 1..18 do
            key(ctx, :down)
            Process.sleep(50)
            key(ctx, :up)
            Process.sleep(150)
          end

          send(parent, :tapped)
        end)

      seen = watch(total(shots) + 250)
      Process.unlink(tapper)
      Process.exit(tapper, :kill)
      assert_volley(seen, shots)
    end

    for {tier, shots} <- @surged do
      test "surged, tier index #{tier}, a tap per shot", ctx do
        equip(ctx, @true_shot, unquote(tier))
        surge(ctx)
        assert_volley(tapped(ctx, unquote(Macro.escape(shots))), unquote(Macro.escape(shots)))
      end
    end

    test "surged, the key held", ctx do
      equip(ctx, @true_shot, 9)
      surge(ctx)
      key(ctx, :down)
      seen = watch(total(@surged[9]) + 600)
      key(ctx, :up)
      assert_volley(seen, @surged[9])
    end
  end

  describe "a tap during the cast" do
    setup ctx, do: equip(ctx, @true_shot, 1)

    # The client refuses a tap with more than its ability queue length (500 ms) left and sends none.
    test "too early is refused to the client's own object, and the cast goes on", ctx do
      tap_key(ctx, 11)
      watch(1_200)
      tap_key(ctx, 12)
      seen = watch(1_200)
      assert [{12, 36_053, @already_casting}] = results(seen)
      assert gone(seen) == [36_052]
      refute 36_053 in started(seen)
    end

    test "too early with the hold option on is dropped without a message", ctx do
      key(ctx, :down)
      key(ctx, :up)
      watch(1_200)
      key(ctx, :down)
      key(ctx, :up)
      seen = watch(1_500)
      assert results(seen) == []
      assert gone(seen) == [36_052]
      refute 36_053 in started(seen)
    end

    test "a held key let go before the cast ends fires no second shot", ctx do
      key(ctx, :down)
      watch(1_800)
      assert queued(ctx) == [@true_shot]
      key(ctx, :up)
      assert queued(ctx) == []
      seen = watch(1_200)
      assert gone(seen) == [36_052]
      refute 36_053 in started(seen)
    end

    test "goes with the cast when that is stopped, and no shot follows", ctx do
      tap_key(ctx, 11)
      [%{id: cast_id}] = for %{op: :start, spell4: 36_052} = e <- watch(1_700), do: e
      tap_key(ctx, 12)
      assert queued(ctx) == [@true_shot]
      Instance.stop_cast(ctx.zone, ctx.player, cast_id)
      seen = watch(1_500)
      assert queued(ctx) == []
      # (its object in the client is let go of, with result Ok: no message)
      assert [{12, _, 0}] = results(seen)
      assert gone(seen) == []
      assert started(seen) == []
    end

    # Surged, the button casts another ability's rows: it is the same button, and its shot is still being cast.
    test "waits for the shot before it when Spell Surge came on in between", ctx do
      tap_key(ctx, 11)
      watch(600)
      surge(ctx)
      watch(1_000)
      assert [_] = Map.values(info(ctx).caster.pending) |> Enum.filter(&(&1.spell4.id == 36_052))
      tap_key(ctx, 12)
      seen = watch(700)
      first = Enum.find(seen, &(&1.op == :go and &1.spell4 == 36_052))
      second = Enum.find(seen, &(&1.op == :start and &1.spell4 == 36_085))
      assert second.at - first.at in -15..60, "#{inspect(seen)}"
    end

    test "the cooldown starts with the last shot, not before", ctx do
      seen = tapped(ctx, @plain[1])
      last = Enum.find(seen, &(&1.op == :start and &1.spell4 == 36_055))
      clear = Enum.find(seen, &(&1.op == :clear))
      assert_in_delta clear.at, last.at, 50
      assert [cooldown | _] = for(%{op: :cooldown} = e <- seen, do: e.at)
      assert_in_delta cooldown, last.at, 50
    end

    # Unchanged: another ability pressed in the global cooldown goes off as that ends, over the cast.
    test "another ability's queued press still goes off with the global cooldown", ctx do
      equip(ctx, @true_shot, 1, [@quick_draw])
      tap_key(ctx, 11)
      watch(700)
      tap_key(ctx, 12, 1)
      seen = watch(700)
      assert [%{at: at} | _] = Enum.filter(seen, &(&1.op == :start and &1.spell4 != 36_052))
      assert_in_delta at, 300, 120
    end

    # A surged tap waits 300 ms longer than the global cooldown; the other ability that takes its place does not.
    test "another ability that replaces a waiting tap goes off with the global cooldown", ctx do
      equip(ctx, @true_shot, 1, [@quick_draw])
      surge(ctx)
      tap_key(ctx, 11)
      watch(850)
      tap_key(ctx, 12)
      tap_key(ctx, 13, 1)
      seen = watch(700)
      assert [%{at: at} | _] = Enum.filter(seen, &(&1.op == :start and &1.spell4 != 36_085))
      assert_in_delta at, 150, 120
    end
  end

  describe "what stays as it was" do
    setup ctx, do: equip(ctx, @true_shot, 1, [@void_slip])

    # True Shot is cast on the move: its rows carry no "Stationary" flag.
    test "walking during the cast stops neither the shot nor the tap that waits", ctx do
      tap_key(ctx, 11)
      watch(1_700)
      tap_key(ctx, 12)
      {x, y, z} = @pos
      Instance.player_moved(ctx.zone, ctx.player, {x + 1.0, y, z}, {0.0, 0.0, 0.0})
      assert queued(ctx) == [@true_shot]
      assert gone(watch(1_500)) == [36_052, 36_053]
    end

    test "Void Slip goes off at once during the cast and leaves the tap that waits", ctx do
      tap_key(ctx, 11)
      watch(1_700)
      tap_key(ctx, 12)
      Instance.cast_spell(ctx.zone, ctx.player, %{spell4_base_id: @void_slip, tier: 1, target_id: 0, client_cast_id: 0})
      seen = watch(200)
      assert %{at: at} = Enum.find(seen, &(&1.op == :start and &1.spell4 == 58_428))
      assert at < 80
      assert queued(ctx) == [@true_shot]
    end
  end

  describe "the rule, on the caster alone" do
    @unit %{guid: 1, type: :player, position: {0.0, 0.0, 0.0}, rotation: {0.0, 0.0, 0.0}}

    defp press(caster, base, now, more \\ %{}),
      do: Caster.cast(caster, Map.merge(%{spell4_base_id: base, tier: 1, target_id: 0}, more), @unit, now)

    defp wake(actions), do: for({:schedule_queued, ms, _} <- actions, do: ms)

    for {name, stop} <- [
          {"crowd control", quote(do: &Caster.interrupt_controlled(&1, @interrupted, @unit, 1_800))},
          {"an interrupt", quote(do: &Caster.interrupt(&1, @interrupted, @unit, 1_800))},
          {"the player's own counter", quote(do: &Caster.counter_own(&1, @interrupted, @unit, 1_800))}
        ] do
      test "#{name} that stops the shot takes the waiting tap with it" do
        {caster, _} = press(Caster.new(), @true_shot, 0)
        {caster, actions} = press(caster, @true_shot, 1_700, %{client_cast_id: 12})
        assert wake(actions) == [300]
        assert map_size(caster.queued) == 1

        {caster, actions} = unquote(stop).(caster)
        assert caster.queued == %{}
        assert caster.pending == %{}
        assert Enum.count(actions, &match?({:to_caster, :server_spell_cast_result, _}, &1)) == 1
      end
    end

    test "another ability's queued press outlives the interrupt, as before" do
      {caster, _} = press(Caster.new(), @true_shot, 0)
      {caster, _} = press(caster, @quick_draw, 700)
      {caster, _} = Caster.interrupt(caster, @interrupted, @unit, 800)
      assert map_size(caster.queued) == 1
    end

    # Bar and global cooldown of the first press: 500 and 750 ms, none and 500 ms.
    test "where the global cooldown is the longer one, a tap waits for that alone" do
      {caster, _} = press(Caster.new(), @psychic_frenzy, 0)
      {caster, actions} = press(caster, @psychic_frenzy, 100)
      assert wake(actions) == [650]
      assert [%{spell4_base_id: @psychic_frenzy} = request] = Map.values(caster.queued)
      refute is_map_key(request, :after_cast)
    end

    test "True Shot is the only class ability whose bar outlasts its global cooldown" do
      longer =
        for spell4 <- Store.list(:spells),
            CastMethod.of(spell4) == CastMethod.rapid_tap(),
            {:ok, %{classIdPlayer: class}} <- [Store.get_spell4_base(spell4.base_spell_id)],
            class in @classes,
            CastMethod.duration(spell4) > (Store.get_spell_cooldown_time(spell4.global_cooldown_id) || 0),
            do: {spell4.base_spell_id, CastMethod.duration(spell4)}

      {:ok, first} = Store.get(:spells, 36_052)
      {:ok, surged} = Store.get(:spells, 36_085)
      assert Enum.frequencies(longer) == %{{first.base_spell_id, 2_000} => 9, {surged.base_spell_id, 1_300} => 9}
    end
  end

  # -- what the client does and sees --------------------------------------------------------------

  defp session(ctx, options) do
    {world_id, instance_id} = ctx.zone

    %{
      session_data: %{
        world_id: world_id,
        instance_id: instance_id,
        entity_guid: ctx.player,
        abilities: for({_, base} <- Enum.sort(info(ctx).spec.sets[0].slots), do: base),
        options: %{0 => options}
      }
    }
  end

  # ClientCastSpell: a tap with the hold option off. (The client made an object `id` for it.)
  defp tap_key(ctx, id, slot \\ 0) do
    Process.put({:pressed, id}, if(slot == 0, do: Process.get(:root), else: @quick_draw))
    data = <<id::little-32, slot::little-16, ctx.creature::little-32, 1>>
    {:ok, _} = CastSpellHandler.handle_cast_packet(:client_cast_spell, data, session(ctx, 0x0))
  end

  # ClientCastSpellContinuous, sent with the hold option (0x2) on: the key goes down or comes up.
  defp key(ctx, way) do
    data = <<0::16, ctx.creature::little-32, if(way == :down, do: 1, else: 0)>>
    {:ok, _} = CastSpellHandler.handle_cast_packet(:client_cast_spell_continuous, data, session(ctx, 0x2))
  end

  # Tap each shot 300 ms before the bar of the one before it ends: the client sends such a tap (Queued).
  defp tapped(ctx, shots) do
    t0 = now()
    tap_key(ctx, 1)

    {seen, _} =
      shots
      |> Enum.with_index(2)
      |> Enum.flat_map_reduce(0, fn {{spell4, bar}, id}, _ ->
        seen = until_started(spell4, t0)
        if id <= length(shots), do: Process.send_after(self(), {:tap, id}, max(bar - 300, 0))
        {seen ++ until_tap(id <= length(shots), ctx, t0), 0}
      end)

    Enum.sort_by(seen ++ watch(700, t0), & &1.at)
  end

  defp until_started(spell4, t0) do
    case next(5_000, t0) do
      nil -> flunk("#{spell4} did not start")
      %{op: :start, spell4: ^spell4} = e -> [e]
      e -> [e | until_started(spell4, t0)]
    end
  end

  defp until_tap(false, _ctx, _t0), do: []

  defp until_tap(true, ctx, t0) do
    receive do
      {:tap, id} ->
        tap_key(ctx, id)
        []
    after
      0 ->
        case next(10, t0) do
          nil -> until_tap(true, ctx, t0)
          e -> [e | until_tap(true, ctx, t0)]
        end
    end
  end

  # What the player's client is sent within `ms`, with the time it came.
  defp watch(ms, t0 \\ nil) do
    t0 = t0 || now()
    watch_until(now() + ms, t0)
  end

  defp watch_until(till, t0) do
    case next(max(till - now(), 0), t0) do
      nil -> if now() < till, do: watch_until(till, t0), else: []
      e -> [e | watch_until(till, t0)]
    end
  end

  # The next packet the tests look at, or nil when none comes within `ms`.
  defp next(ms, t0) do
    till = now() + ms

    receive do
      {:sent, @id, op, data} ->
        case event(op, data) do
          nil -> next(max(till - now(), 0), t0)
          e -> Map.put(e, :at, now() - t0)
        end
    after
      ms -> nil
    end
  end

  defp event(:server_spell_start, data) do
    [id, spell4] = fields(data, [32, 18])
    Process.put({:cast, id}, spell4)
    %{op: :start, id: id, spell4: spell4}
  end

  # The player's own press, bound to the object the client made for it.
  defp event(:server_spell_confirm_cast, data) do
    [client, id] = fields(data, [32, 32])
    spell4 = Process.get({:pressed, client})
    Process.put({:cast, id}, spell4)
    %{op: :start, id: id, client: client, spell4: spell4}
  end

  defp event(:server_spell_go, data) do
    [id] = fields(data, [32])
    %{op: :go, id: id, spell4: Process.get({:cast, id})}
  end

  defp event(:server_spell_cast_result, data) do
    [client, spell4, result] = fields(data, [32, 18, 9])
    %{op: :result, client: client, spell4: spell4, result: result}
  end

  defp event(:server_spell_threshold_start, _), do: %{op: :open}
  defp event(:server_spell_threshold_update, _), do: %{op: :update}
  defp event(:server_spell_threshold_clear, _), do: %{op: :clear}
  defp event(:server_spell_cooldown_start, _), do: %{op: :cooldown}
  defp event(_, _), do: nil

  defp fields(data, sizes) do
    {values, _} =
      Enum.map_reduce(sizes, PacketReader.new(data), fn size, r ->
        {:ok, value, r} = PacketReader.read_bits(r, size)
        {value, r}
      end)

    values
  end

  defp now, do: System.monotonic_time(:millisecond)
  defp total(shots), do: shots |> Enum.map(&elem(&1, 1)) |> Enum.sum()

  @shots Enum.flat_map(Map.values(@plain) ++ Map.values(@surged), fn shots -> Enum.map(shots, &elem(&1, 0)) end)
  defp started(seen), do: for(%{op: :start, spell4: s} <- seen, s in @shots, do: s)
  defp gone(seen), do: for(%{op: :go, spell4: s} <- seen, s in @shots, do: s)
  defp results(seen), do: for(%{op: :result} = e <- seen, do: {e.client, e.spell4, e.result})

  # Every shot of the volley starts once the one before it has gone off and goes off its own bar later; the window
  # opens, moves on with each shot and closes with the last, and no press is refused.
  defp assert_volley(seen, shots) do
    spells = Enum.map(shots, &elem(&1, 0))
    times = for %{op: op, spell4: s, at: at} <- seen, op in [:start, :go], s in spells, do: {op, s, at}
    assert started(seen) |> Enum.take(length(spells)) == spells, inspect(times)
    assert gone(seen) |> Enum.take(length(spells)) == spells, inspect(times)

    at = fn op, spell4 -> Enum.find_value(times, fn {o, s, t} -> if o == op and s == spell4, do: t end) end

    for {{spell4, bar}, i} <- Enum.with_index(shots) do
      assert_in_delta at.(:go, spell4) - at.(:start, spell4), bar, 80, "the bar of #{spell4}: #{inspect(times)}"

      if i > 0 do
        before = at.(:go, Enum.at(spells, i - 1))
        # (a repeat of the held key that comes just late is due 100 ms later)
        assert at.(:start, spell4) - before in -15..130,
               "#{spell4} started #{at.(:start, spell4) - before} ms after the shot before it: #{inspect(times)}"
      end
    end

    assert results(seen) == [], "a press was refused: #{inspect(results(seen))}"
    assert Enum.count(seen, &(&1.op == :open)) == 1
    assert Enum.count(seen, &(&1.op == :update)) == length(shots) - 1
    assert Enum.count(seen, &(&1.op == :clear)) == 1
  end

  # -- the player ---------------------------------------------------------------------------------

  defp equip(ctx, base, tier, others \\ []) do
    packet = %ClientRequestActionSetChanges{
      actions: [base | others],
      action_set_index: 0,
      action_tiers: [{base, tier}]
    }

    eventually(
      fn ->
        :ok = Instance.update_creature(ctx.zone, ctx.creature, &%{&1 | ai: AI.exit_combat(&1.ai)})
        replace(ctx, &%{&1 | players_in_combat: MapSet.new()})
        Instance.spec_request(ctx.zone, ctx.player, {:changes, packet})
        set = info(ctx).spec.sets[0]
        set.slots[0] == base and Map.get(set.tiers, base, 1) == tier
      end,
      5_000,
      "the action set with #{base} at tier index #{tier} was refused"
    )

    {spell4, _} = hd(Map.get(@plain, tier))
    Process.put(:root, spell4)
    flush_sent()
    :ok
  end

  # Spell Surge's buff, with the Spell Power it needs: a press casts the surged spell.
  defp surge(ctx) do
    Instance.change_vital(ctx.zone, ctx.player, 19, 100)
    Instance.cast_spell(ctx.zone, ctx.player, %{spell4_id: @spell_surge_buff, target_id: ctx.player, user_initiated: false})

    eventually(fn ->
      Enum.any?(Map.values(Map.get(info(ctx), :auras) || %{}), &(&1.spell4_id == @spell_surge_buff))
    end)

    plain = Process.get(:root)
    tier = Enum.find_value(@plain, fn {tier, [{s, _} | _]} -> if s == plain, do: tier end)
    Process.put(:root, @surged[tier] |> hd() |> elem(0))
    flush_sent()
  end

  defp replace(%{zone: {world_id, instance}}, fun), do: :sys.replace_state(Instance.via_tuple(world_id, instance), fun)
  defp info(ctx), do: zone_state(ctx.zone).player_info[ctx.player]
  defp queued(ctx), do: for({_, r} <- info(ctx).caster.queued, do: r.spell4_base_id)
end
