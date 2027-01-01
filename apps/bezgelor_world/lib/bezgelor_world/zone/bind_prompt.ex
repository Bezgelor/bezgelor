defmodule BezgelorWorld.Zone.BindPrompt do
  @moduledoc """
  The question a Transmat Terminal asks before it becomes the player's recall point.

  A right-click on a terminal (WildStar64.exe `0x14039c1e0`) takes the spell GameFormula 472 names,
  8566 "Bind to Transmatter Terminal", builds the client's own object for it with the terminal as
  its target and sends ClientCastBindPointSpell at once. Nothing has been asked yet: the spell's
  cast method is ClientSideInteraction, and the client opens that window ("Are you sure you want to
  bind your recall point to this Transmat Terminal?", ClientSideInteraction 175) on the cast's
  ServerSpellStart (`0x14053dd00`). So the server casts the spell and waits for the answer
  (ClientSpellClientSideInteraction): Yes is a success, No and the window's close button are a
  failure. A window nobody answers ends with the cast's own time limit.

  The cast shows the spell only (`visual_only`): its two effect rows, a 2.6 s change of the player's
  move speed and an Activate on the terminal, do not run. The bind credits the terminal itself
  (`BezgelorWorld.Zone.Instance.bound/4`).

  Pure over the player's `BezgelorWorld.Spell.Caster`; the zone (`BezgelorWorld.Zone.Instance`)
  hands a Yes to the player's connection, which checks again and stores the bind point
  (`BezgelorWorld.Handler.BindHandler.confirmed/2`).
  """

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.Caster

  @bind_formula 472
  # The client's own default for that formula.
  @bind_spell 8566

  @doc "Spell4 id of the bind question (GameFormula 472)."
  @spec spell4_id() :: pos_integer()
  def spell4_id do
    case Store.get_game_formula(@bind_formula) do
      {:ok, %{dataint0: id}} when is_integer(id) and id > 0 -> id
      _ -> @bind_spell
    end
  end

  @doc """
  Ask the player `unit` whether to bind at `terminal`. `client_cast_id` is the id of the client's
  own spell object, so a refused cast reaches it. A question still open is closed first: the last
  terminal pressed is the one a Yes binds to.
  """
  @spec ask(Caster.t(), map(), non_neg_integer(), non_neg_integer(), integer()) ::
          {Caster.t(), [Caster.action()]}
  def ask(caster, unit, terminal, client_cast_id, now) do
    spell4_id = spell4_id()

    {caster, closed} =
      for {cast_id, cast} <- caster.pending, waiting?(cast, spell4_id), reduce: {caster, []} do
        {caster, actions} ->
          {caster, more} = Caster.stop(caster, cast_id, unit, now)
          {caster, actions ++ more}
      end

    request = %{
      spell4_id: spell4_id,
      target_id: terminal,
      user_initiated: false,
      visual_only: true,
      client_cast_id: client_cast_id
    }

    {caster, asked} = Caster.cast(caster, request, unit, now)
    {caster, closed ++ asked}
  end

  @doc "The terminal the cast `cast_id` asks about while its question is open, else nil."
  @spec terminal(Caster.t(), non_neg_integer()) :: non_neg_integer() | nil
  def terminal(caster, cast_id) do
    with %{target_id: terminal} = cast <- Map.get(caster.pending, cast_id),
         true <- waiting?(cast, spell4_id()) do
      terminal
    else
      _ -> nil
    end
  end

  defp waiting?(%{csi: :waiting, spell4: %{id: id}}, spell4_id), do: id == spell4_id
  defp waiting?(_cast, _spell4_id), do: false
end
