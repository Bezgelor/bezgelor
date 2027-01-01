defmodule BezgelorWorld.Recall do
  @moduledoc """
  Binding to a Transmat Terminal and recalling to the bind point. Neither is in
  NexusForever beyond the message names; the rules are the client's.

  ## Binding

  Right-clicking a Transmat Terminal (an entity of type BindPoint, 19) sends
  ClientCastBindPointSpell (cast id, unit id) at once. The server checks the unit
  is a terminal in the player's zone within reach (`BezgelorWorld.Interaction`)
  and that the player's faction fits the bind point (`BezgelorWorld.BindPoint`),
  then casts "Bind to Transmatter Terminal" (Spell4 8566, range 10), whose
  ClientSideInteraction 175 asks "Are you sure you want to bind your recall point
  to this Transmat Terminal?" (`BezgelorWorld.Zone.BindPrompt`). On Yes the server
  checks again, stores the bind point and answers ServerBindPoint (which is what
  makes `GameLib.HasBindPoint()` true: the Recall button and the Stuck window's
  Bind button appear).

  ## Recalling

  The Recall button and the Stuck window send ClientStuck (`RecallBind`, cast
  id). The client already checked it can cast the recall spell; the server
  starts that cast in the player's zone: Spell4 49881 "Recall - Transmat
  [10s cast]" (GameFormula 971), a 10 second cast with a 20 minute cooldown
  (SpellCoolDown 168, shared with the hearthstone spell 8568 "Recall -
  Transmat"), whose effect 65 (Teleport) without a WorldLocation takes the
  caster to its bind point. Moving breaks the cast, as for any cast. A cooldown
  still running refuses the cast (the caster's cooldown check), as does a missing
  bind point.

  The cooldown outlives a logout (`characters.recall_ready_at`).

  ## The Stuck window's death

  `RecallDeath` casts Spell4 52577 (free, a 20 minute cooldown that also outlives a logout,
  `characters.stuck_ready_at`) or, while that cools down, 53455 (no cooldown, the death costs
  durability). Its SupportStuck effect kills the caster, whose death screen offers no Wake Here.
  `BezgelorWorld.Zone.UnstuckHooks` holds the rules for fights.

  ## Recall to house

  `RecallHouse` casts Spell4 49882 (GameFormula 972), whose HousingTeleport
  effect (22) takes the caster to its residence (`BezgelorWorld.Housing`,
  `BezgelorWorld.Zone.HousingHooks.recall/2`). `house_destination/1` answers
  `{:error, :no_residence}` for a character without one.
  """

  alias BezgelorData.Store
  alias BezgelorDb.CharacterServices
  alias BezgelorWorld.{BindPoint, Interaction}
  alias BezgelorWorld.Zone.Instance, as: ZoneInstance

  require Logger

  # GameFormula 971 / 972 dataint0 (the client's own defaults 0xC2D9 / 0xC2DA).
  @spell_recall_bind 49881
  @spell_recall_house 49882
  # The Stuck window's unstuck (GameFormula 994): "Stuck", a 10 s cast whose SupportStuck
  # effect kills the caster; free every 20 minutes, else the variant that costs durability.
  @spell_stuck 52577
  @spell_stuck_paid 53455
  # Spell4 52577's spellCoolDown: the free death's cooldown (the paid variant has none).
  @stuck_cooldown_ms 1_200_000
  # Spells sharing SpellCoolDown 168 (the bind recall cooldown group).
  @bind_cooldown_group 168
  @bind_cooldown_spells [8568, 49881]
  @default_cooldown_ms 1_200_000

  @doc "Spell4 id the client casts for a recall to the bind point."
  def spell_bind, do: @spell_recall_bind

  @doc "Spell4 id of the recall to the residence."
  def spell_house, do: @spell_recall_house

  @doc "The Recall cooldown in milliseconds (SpellCoolDown 168)."
  @spec cooldown_ms() :: pos_integer()
  def cooldown_ms, do: Store.get_spell_cooldown_time(@bind_cooldown_group) || @default_cooldown_ms

  # -- binding ----------------------------------------------------------------------

  @doc """
  Bind a character to the terminal `unit_id`: `bindable/2`, then the bind point is
  stored.
  """
  @spec bind(map(), non_neg_integer(), non_neg_integer()) ::
          {:ok, BindPoint.t()} | {:error, atom()}
  def bind(session, character_id, unit_id) do
    with {:ok, bind_point} <- bindable(session, unit_id),
         :ok <- CharacterServices.set_bind_point(character_id, bind_point.id) do
      {:ok, bind_point}
    end
  end

  @doc """
  May the session's player bind to the terminal `unit_id`? Changes nothing.
  `{:ok, bind_point}` or `{:error, reason}`: `:no_unit` (not in the zone),
  `:not_a_terminal`, `:too_far`, `:unknown_bind_point` (no known place),
  `:wrong_faction`.
  """
  @spec bindable(map(), non_neg_integer()) :: {:ok, BindPoint.t()} | {:error, atom()}
  def bindable(session, unit_id) do
    with {:ok, unit} <- Interaction.unit(session, unit_id) |> or_else(:no_unit),
         id when is_integer(id) <-
           BindPoint.for_creature(unit.creature_id) || {:error, :not_a_terminal},
         true <- unit.entity_type == BindPoint.entity_type() || {:error, :not_a_terminal},
         true <- Interaction.in_range?(session, unit.position) || {:error, :too_far},
         %{} = bind_point <- BindPoint.get(id) || {:error, :unknown_bind_point},
         true <-
           BindPoint.faction_allowed?(bind_point, faction(session)) || {:error, :wrong_faction} do
      {:ok, bind_point}
    else
      {:error, _} = error -> error
      _ -> {:error, :not_a_terminal}
    end
  end

  defp or_else({:ok, _} = ok, _reason), do: ok
  defp or_else(:error, reason), do: {:error, reason}

  defp faction(session) do
    case session[:character] do
      %{faction_id: faction_id} -> faction_id
      _ -> 0
    end
  end

  # -- recalling --------------------------------------------------------------------

  @doc """
  Start the recall cast for a ClientStuck action (`:recall_bind` or
  `:recall_house`). `:ok` once the cast is handed to the zone, or
  `{:error, reason}` (`:no_bind_point`, `:no_residence`).
  """
  @spec start(map(), :recall_bind | :recall_house | :recall_death, non_neg_integer()) ::
          :ok | {:error, atom()}
  def start(session, :recall_bind, cast_id) do
    case destination(session[:character_id]) do
      {:ok, _location} -> cast(session, @spell_recall_bind, cast_id)
      {:error, _} = error -> error
    end
  end

  def start(session, :recall_house, cast_id) do
    case house_destination(session[:character_id]) do
      {:ok, _location} -> cast(session, @spell_recall_house, cast_id)
      {:error, _} = error -> error
    end
  end

  def start(session, :recall_death, cast_id) do
    with world_id when not is_nil(world_id) <- session[:world_id],
         guid when not is_nil(guid) <- session[:entity_guid] do
      ZoneInstance.cast_spell({world_id, session[:instance_id] || 1}, guid, %{
        spell4_id: @spell_stuck,
        on_cooldown_spell4_id: @spell_stuck_paid,
        tier: 1,
        target_id: 0,
        client_cast_id: cast_id
      })

      :ok
    else
      _ -> {:error, :not_in_world}
    end
  end

  @doc "Start a recall spell (`spell4_id`) for the session's player in its zone."
  @spec cast_spell(map(), non_neg_integer(), non_neg_integer()) :: :ok | {:error, atom()}
  def cast_spell(session, spell4_id, cast_id), do: cast(session, spell4_id, cast_id)

  defp cast(session, spell4_id, cast_id) do
    with world_id when not is_nil(world_id) <- session[:world_id],
         guid when not is_nil(guid) <- session[:entity_guid] do
      ZoneInstance.cast_spell({world_id, session[:instance_id] || 1}, guid, %{
        spell4_id: spell4_id,
        tier: 1,
        target_id: 0,
        client_cast_id: cast_id
      })

      :ok
    else
      _ -> {:error, :not_in_world}
    end
  end

  @doc """
  Where a recall takes a character: its bind point, as a Teleport location.
  `{:error, :no_bind_point}` without one, `{:error, :unknown_bind_point}` when
  the bind point has no known place.
  """
  @spec destination(integer() | nil) :: {:ok, map()} | {:error, atom()}
  def destination(character_id) when is_integer(character_id) do
    case CharacterServices.get(character_id) do
      %{bind_point_id: id} when id > 0 ->
        case BindPoint.get(id) do
          nil -> {:error, :unknown_bind_point}
          bind_point -> {:ok, BindPoint.arrival(bind_point)}
        end

      _ ->
        {:error, :no_bind_point}
    end
  end

  def destination(_), do: {:error, :no_bind_point}

  @doc """
  Where a recall to the residence takes a character: its residence's entrance
  (`BezgelorWorld.Housing.house_destination/1`); `config :bezgelor_world,
  :house_destination_fun` (one argument, the character id) overrides it.
  """
  @spec house_destination(integer() | nil) :: {:ok, map()} | {:error, atom()}
  def house_destination(character_id) do
    case Application.get_env(:bezgelor_world, :house_destination_fun) do
      fun when is_function(fun, 1) -> fun.(character_id)
      _ -> BezgelorWorld.Housing.house_destination(character_id)
    end
  end

  @doc """
  The recall happened (the cast's Teleport effect ran): start the persisted
  cooldown. Returns the new `recall_ready_at`.
  """
  @spec cooldown_started(integer(), DateTime.t()) :: DateTime.t()
  def cooldown_started(character_id, now \\ DateTime.utc_now()) do
    ready_at = DateTime.add(now, cooldown_ms(), :millisecond)
    _ = CharacterServices.set_recall_ready_at(character_id, ready_at)
    ready_at
  end

  @doc """
  The Stuck window's free death happened: start its persisted cooldown. Returns the new
  `stuck_ready_at`.
  """
  @spec unstuck_started(integer(), DateTime.t()) :: DateTime.t()
  def unstuck_started(character_id, now \\ DateTime.utc_now()) do
    ready_at = DateTime.add(now, @stuck_cooldown_ms, :millisecond)
    _ = CharacterServices.set_stuck_ready_at(character_id, ready_at)
    ready_at
  end

  @doc """
  The spell cooldowns a character logs in with because of the Recall cooldown:
  `%{spell4_id => remaining_ms}` (empty when it is over).
  """
  @spec persisted_cooldowns(map(), DateTime.t()) :: %{non_neg_integer() => pos_integer()}
  def persisted_cooldowns(character, now \\ DateTime.utc_now()) do
    recall =
      case CharacterServices.recall_remaining_ms(
             %{recall_ready_at: Map.get(character, :recall_ready_at)},
             now
           ) do
        0 -> %{}
        ms -> Map.new(@bind_cooldown_spells, &{&1, ms})
      end

    case CharacterServices.recall_remaining_ms(
           %{recall_ready_at: Map.get(character, :stuck_ready_at)},
           now
         ) do
      0 -> recall
      ms -> Map.put(recall, @spell_stuck, ms)
    end
  end
end
