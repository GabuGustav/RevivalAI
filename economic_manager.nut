/*
 * Reserve-first finance policy. Routine expansion is funded from cash, not
 * automatic borrowing to an arbitrary balance target.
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
    function ManageLiquidity(reserve, max_loan) {
        this.emergency_reserve = reserve;
        this.loan_ceiling = max_loan;
        local balance = this.GetBalance();
        local loan = this.GetLoan();
        local interval = AICompany.GetLoanInterval();
        local maximum = AICompany.GetMaxLoanAmount();
        if (interval <= 0) return;
        if (balance < reserve / 3 && loan < maximum && loan < max_loan) {
            local missing = reserve - balance;
            local draw = ((missing + interval - 1) / interval).tointeger() * interval;
            local next_loan = loan + draw;
            if (next_loan > maximum) next_loan = maximum;
            if (next_loan > max_loan) next_loan = max_loan;
            if (next_loan > loan) {
                AICompany.SetLoanAmount(next_loan);
                AILog.Warning("[Finance] Emergency liquidity draw: " + (next_loan - loan) + ".");
            }
            return;
        }
        if (loan > 0 && balance > reserve + interval * 3) {
            local repayment = (((balance - reserve - interval * 2) / interval).tointeger()) * interval;
            if (repayment > loan) repayment = loan;
            if (repayment > 0) {
                AICompany.SetLoanAmount(loan - repayment);
                AILog.Info("[Finance] Repaid " + repayment + " from surplus cash.");
            }
        }
    }
}
