/*
 * Aggressive mode is conditional: retaliate against live encroachment, otherwise
 * continue normal expansion rather than remaining in a permanent retaliation loop.
 */
class RevivalStrategyManager {
    function ChooseAction(mode, active_rivals) {
        if (active_rivals > 0) return "retaliate";
        if (mode == 1) return "piggyback";
        return "expand";
    }
}
