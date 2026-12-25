defmodule BezgelorWorld.LiveEvents.WinterfestSkiesTest do
  @moduledoc """
  The Winterfest skies of Thayd (Spell4 83708) and Illium (83709) come by themselves
  (`BezgelorWorld.Zone.LiveEventAuras`): a player in the city while Winterfest runs has the aura, on
  entering, after a relog and when the event starts; it goes when the player leaves the city and when the
  event ends.

  The rows say where and when the aura may be (prerequisites 40058 and 40059: live event 14 and the city's
  zone) and nothing in the client says who casts it, so that it comes unasked is our choice.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.LiveEvents
  alias BezgelorWorld.Script.Commands
  alias BezgelorWorld.Zone.LiveEventAuras

  @thayd_spell 83_708
  @illium_spell 83_709
  @shades_eve_thayd 75_744
  @shades_eve_illium 75_799
  @thayd 122
  # A zone inside Thayd (WorldZone 2545 has parentZoneId 122): InSubZone counts it as Thayd.
  @inside_thayd 2545
  @illium 2191
  # Outside both cities (WorldZone 51, inside 50).
  @elsewhere 51
  # A plain buff's aura (24881), which `/c script aura` puts on a player in any zone. The zone runs the messages it
  # was sent in order, so once this aura is on, everything sent before it has been handled: "no aura" is
  # then an answer and not a race.
  @control 24_881

  setup do
    before = Application.get_env(:bezgelor_world, :live_event_overrides, %{})

    on_exit(fn -> Application.put_env(:bezgelor_world, :live_event_overrides, before) end)
    :ok
  end

  # Set the event without telling the zones (as if it had been on or off since before the test).
  defp set_event(mode),
    do: Application.put_env(:bezgelor_world, :live_event_overrides, %{"winterfest" => mode})

  defp held?(zone, player, spell),
    do: Enum.any?(Instance.spell_state(zone, player)[:auras] || [], &(&1.spell4_id == spell))

  defp wait_for(zone, player, spell),
    do: eventually(fn -> held?(zone, player, spell) end, 3_000)

  defp wait_without(zone, player, spell),
    do: eventually(fn -> not held?(zone, player, spell) end, 3_000)

  defp player_in(zone, zone_id, id) do
    enter(zone, connection(), id: id, character: [world_zone_id: zone_id])
  end

  # Everything the zone was sent before this call has been handled when it returns.
  defp settle(zone, player) do
    assert Commands.run(["aura", "#{@control}"], zone, player) =~ "on you"
    assert wait_for(zone, player, @control), "the control aura did not arrive"
  end

  # How often `spell` was cast before the control (`settle/2`), from the ServerSpellStarts the player was sent
  # (the cast's id in 32 bits, then the Spell4 id in 18). Packets keep their order but reach the test later
  # than the zone's state does (the client's parser reads each one first), so it reads up to the control's.
  defp casts_before_control(spell, count \\ 0) do
    receive do
      {:sent, :server_spell_start, data, _verdict} ->
        {:ok, _cast, reader} = PacketReader.read_uint32(PacketReader.new(data))

        case PacketReader.read_bits(reader, 18) do
          {:ok, @control, _reader} -> count
          {:ok, ^spell, _reader} -> casts_before_control(spell, count + 1)
          _ -> casts_before_control(spell, count)
        end
    after
      10_000 -> flunk("no ServerSpellStart of the control spell; #{count} of #{spell} before it")
    end
  end

  test "the rule finds the skies of Winterfest and Shade's Eve in the client's rows and nothing else" do
    assert LiveEventAuras.spells() == [
             {@shades_eve_thayd, 34_134},
             {@shades_eve_illium, 34_166},
             {@thayd_spell, 40_058},
             {@illium_spell, 40_059}
           ]
  end

  test "each event has its own sky: Shade's Eve's comes with Shade's Eve and not with Winterfest" do
    set_event(:on)
    zone = start_zone()
    player = player_in(zone, @thayd, 9_410)
    assert wait_for(zone, player, @thayd_spell), "Thayd's Winterfest skybox did not arrive"
    settle(zone, player)
    refute held?(zone, player, @shades_eve_thayd), "Shade's Eve's sky is on during Winterfest"

    :ok = LiveEvents.override("winterfest", :off)
    :ok = LiveEvents.override("shades_eve", :on)
    assert wait_for(zone, player, @shades_eve_thayd), "Shade's Eve's sky did not come with the event"
    assert wait_without(zone, player, @thayd_spell), "Winterfest's sky stayed"

    :ok = LiveEvents.override("shades_eve", :off)
    assert wait_without(zone, player, @shades_eve_thayd), "Shade's Eve's sky stayed after the event"
  end

  test "Thayd: the skybox is on a player who enters the city while Winterfest is on" do
    set_event(:on)
    zone = start_zone()
    player = player_in(zone, @thayd, 9_401)

    assert wait_for(zone, player, @thayd_spell), "Thayd's skybox aura did not arrive"
    refute held?(zone, player, @illium_spell), "Illium's skybox aura is on a player in Thayd"
  end

  test "Illium: the skybox is on a player who enters the city while Winterfest is on" do
    set_event(:on)
    zone = start_zone()
    player = player_in(zone, @illium, 9_402)

    assert wait_for(zone, player, @illium_spell), "Illium's skybox aura did not arrive"
    refute held?(zone, player, @thayd_spell), "Thayd's skybox aura is on a player in Illium"
  end

  test "a player in a zone inside Thayd has Thayd's skybox" do
    set_event(:on)
    zone = start_zone()
    player = player_in(zone, @inside_thayd, 9_403)

    assert wait_for(zone, player, @thayd_spell), "no skybox aura in a zone inside Thayd"
  end

  test "outside the two cities there is no skybox, with Winterfest on, until the player enters one" do
    set_event(:on)
    zone = start_zone()
    player = player_in(zone, @elsewhere, 9_404)
    settle(zone, player)

    refute held?(zone, player, @thayd_spell), "Thayd's skybox is on a player outside Thayd"
    refute held?(zone, player, @illium_spell), "Illium's skybox is on a player outside Illium"

    Instance.zone_entered(zone, player, @thayd)
    assert wait_for(zone, player, @thayd_spell), "Thayd's skybox did not come on entering Thayd"
  end

  test "with Winterfest off there is no skybox; it comes when the event starts and goes when it ends" do
    set_event(:off)
    zone = start_zone()
    thayd = player_in(zone, @thayd, 9_405)
    illium = player_in(zone, @illium, 9_406)
    settle(zone, thayd)
    settle(zone, illium)

    refute held?(zone, thayd, @thayd_spell), "Thayd's skybox is on while Winterfest is off"
    refute held?(zone, illium, @illium_spell), "Illium's skybox is on while Winterfest is off"

    # The event starts while both are in their city.
    :ok = LiveEvents.override("winterfest", :on)

    assert wait_for(zone, thayd, @thayd_spell),
           "Thayd's skybox did not come when Winterfest started"

    assert wait_for(zone, illium, @illium_spell),
           "Illium's skybox did not come when Winterfest started"

    # The event ends while they are there.
    :ok = LiveEvents.override("winterfest", :off)
    assert wait_without(zone, thayd, @thayd_spell), "Thayd's skybox stayed after Winterfest ended"

    assert wait_without(zone, illium, @illium_spell),
           "Illium's skybox stayed after Winterfest ended"
  end

  test "the skybox goes when the player leaves the city and comes back with the return" do
    set_event(:on)
    zone = start_zone()
    player = player_in(zone, @thayd, 9_407)
    assert wait_for(zone, player, @thayd_spell), "Thayd's skybox did not arrive"

    # To Illium: Illium's sky replaces Thayd's.
    Instance.zone_entered(zone, player, @illium)

    assert wait_for(zone, player, @illium_spell),
           "Illium's skybox did not arrive on entering Illium"

    assert wait_without(zone, player, @thayd_spell), "Thayd's skybox stayed in Illium"

    # Out of both.
    Instance.zone_entered(zone, player, @elsewhere)
    assert wait_without(zone, player, @illium_spell), "Illium's skybox stayed outside the city"
    refute held?(zone, player, @thayd_spell)

    # Back, to a zone inside Thayd.
    Instance.zone_entered(zone, player, @inside_thayd)
    assert wait_for(zone, player, @thayd_spell), "Thayd's skybox did not come back"
  end

  test "the skybox is cast once: not again for the zone report after a login, nor inside the city" do
    set_event(:on)
    zone = start_zone()
    player = player_in(zone, @thayd, 9_408)
    # The client's own report of the zone, right behind the login.
    Instance.zone_entered(zone, player, @thayd)
    assert wait_for(zone, player, @thayd_spell), "Thayd's skybox did not arrive"

    Instance.zone_entered(zone, player, @inside_thayd)
    Instance.zone_entered(zone, player, @thayd)
    settle(zone, player)

    assert held?(zone, player, @thayd_spell), "Thayd's skybox went inside Thayd"
    casts = casts_before_control(@thayd_spell)
    assert casts == 1, "Thayd's skybox was cast #{casts} times, not once"
  end

  test "after a relog the skybox is back, and not back once Winterfest has ended" do
    set_event(:on)
    zone = start_zone()
    player = player_in(zone, @thayd, 9_409)
    assert wait_for(zone, player, @thayd_spell), "Thayd's skybox did not arrive"

    # Logs out: the zone drops the player and its auras.
    Instance.leave(zone, player)

    player = player_in(zone, @thayd, 9_409)

    assert wait_for(zone, player, @thayd_spell),
           "Thayd's skybox did not come back after the relog"

    Instance.leave(zone, player)
    set_event(:off)
    player = player_in(zone, @thayd, 9_409)
    settle(zone, player)
    refute held?(zone, player, @thayd_spell), "Thayd's skybox came back after Winterfest ended"
  end

  @tag timeout: 120_000
  test "the skybox is still on 1 s and 60 s after it came, in both cities" do
    set_event(:on)
    zone = start_zone()
    thayd = player_in(zone, @thayd, 9_410)
    illium = player_in(zone, @illium, 9_411)
    assert wait_for(zone, thayd, @thayd_spell)
    assert wait_for(zone, illium, @illium_spell)
    arrived = System.monotonic_time(:millisecond)

    for {after_ms, label} <- [{1_000, "1 s"}, {60_000, "60 s"}] do
      Process.sleep(max(arrived + after_ms - System.monotonic_time(:millisecond), 0))
      assert held?(zone, thayd, @thayd_spell), "Thayd's skybox was gone #{label} after it came"
      assert held?(zone, illium, @illium_spell), "Illium's skybox was gone #{label} after it came"
    end
  end
end
