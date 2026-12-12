/*
 * Liquidity policy: retain an emergency reserve while maintaining enough
 * working capital for planned expansion. Borrowing is capped by the configured ceiling.
 */
class RevivalEconomicManager {
    company_id = null;
    emergency_reserve = 750000;
    loan_ceiling = 8000000;
    constructor(comp_id) { this.company_id = comp_id; }
    function GetBalance() { return AICompany.GetBankBalance(this.company_id); }
    function GetLoan() { return AICompany.GetLoanAmount(); }
    function GetAvailableBudget() {
        local amount = this.GetBalance() - this.emergency_reserve;
        return amount > 0 ? amount : 0;
    }
    function CanInvest(cost, reserve_after) {
        if (cost < 0 || reserve_after < 0) return false;
        return this.GetBalance() >= cost + reserve_after;
    }
    function ManageLiquidity(reserve, max_loan, expansion_target) {
        this.emergency_reserve = reserve;
        this.loan_ceiling = max_loan;
        local balance = this.GetBalance();
        local loan = this.GetLoan();
        local interval = AICompany.GetLoanInterval();
        local maximum = AICompany.GetMaxLoanAmount();
        if (interval <= 0) return;

        // Preserve an emergency cash floor, but also provide enough working
        // capital for the first viable route. Without this, a new company can
        // remain below every CanInvest() threshold forever.
        local loan_limit = max_loan;
        if (loan_limit > maximum) loan_limit = maximum;
        if (balance < expansion_target && loan < loan_limit) {
            local missing = expansion_target - balance;
            local draw = (((missing + interval - 1) / interval).tointeger()) * interval;
            local next_loan = loan + draw;
            if (next_loan > loan_limit) next_loan = loan_limit;
            if (next_loan > loan) {
                AICompany.SetLoanAmount(next_loan);
                AILog.Warning("[Finance] Expansion funding draw: " + (next_loan - loan) +
                    "; cash target=" + expansion_target + ", loan=" + next_loan + ".");
            }
            return;
        }

        // Repay only genuine surplus above the operating-capital target. This
        // prevents debt repayment from immediately starving construction.
        if (loan > 0 && balance > expansion_target + 1500000) {
            local repayable = (((balance - expansion_target - 1000000) / interval).tointeger()) * interval;
            if (repayable > loan) repayable = loan;
            if (repayable > 0) {
                AICompany.SetLoanAmount(loan - repayable);
                AILog.Info("[Finance] Repaid " + repayable + " from surplus above expansion capital.");
            }
        }
    }
}
