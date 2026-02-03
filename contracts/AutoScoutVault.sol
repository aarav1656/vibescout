// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "@openzeppelin/contracts/access/Ownable.sol";
import "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";

/**
 * @title AutoScoutVault
 * @notice Vault that holds USDT deposits and allows an authorized operator (AI agent)
 *         to execute token investments based on VibeScout analysis.
 * @dev Users deposit USDT, configure a daily budget, and the operator can invest
 *      up to that budget per day on their behalf.
 */
contract AutoScoutVault is Ownable {
    using SafeERC20 for IERC20;

    // ──────────────────────────────────────────────────────────────────────────
    // Types
    // ──────────────────────────────────────────────────────────────────────────

    struct UserConfig {
        uint256 dailyBudget;      // Max USDT the agent can invest per day
        uint256 maxPerTrade;      // Max USDT per single trade
        uint8 minVibeScore;       // Minimum vibe score to allow investment (0-100)
        bool active;              // Whether auto-invest is enabled
    }

    struct DailySpend {
        uint256 amount;
        uint256 resetDay;         // Day number (block.timestamp / 1 days)
    }

    struct Investment {
        address user;
        address tokenAddress;
        uint256 usdtAmount;
        uint256 timestamp;
        uint256 vibeScore;
    }

    // ──────────────────────────────────────────────────────────────────────────
    // State
    // ──────────────────────────────────────────────────────────────────────────

    /// @notice The USDT token contract
    IERC20 public immutable usdt;

    /// @notice Authorized operator (backend / AI agent)
    address public operator;

    /// @notice User address → USDT deposit balance
    mapping(address => uint256) public deposits;

    /// @notice User address → auto-invest configuration
    mapping(address => UserConfig) public userConfigs;

    /// @notice User address → daily spend tracker
    mapping(address => DailySpend) public dailySpends;

    /// @notice All investments ever executed
    Investment[] public investments;

    /// @notice User address → array of investment indices
    mapping(address => uint256[]) public investmentsByUser;

    // ──────────────────────────────────────────────────────────────────────────
    // Events
    // ──────────────────────────────────────────────────────────────────────────

    event Deposited(address indexed user, uint256 amount);
    event Withdrawn(address indexed user, uint256 amount);
    event ConfigUpdated(address indexed user, uint256 dailyBudget, uint256 maxPerTrade, uint8 minVibeScore, bool active);
    event InvestmentExecuted(
        uint256 indexed investmentId,
        address indexed user,
        address indexed tokenAddress,
        uint256 usdtAmount,
        uint256 vibeScore
    );
    event OperatorUpdated(address oldOperator, address newOperator);

    // ──────────────────────────────────────────────────────────────────────────
    // Constructor
    // ──────────────────────────────────────────────────────────────────────────

    constructor(address _usdt, address _operator) Ownable(msg.sender) {
        require(_usdt != address(0), "AutoScoutVault: zero USDT address");
        require(_operator != address(0), "AutoScoutVault: zero operator address");
        usdt = IERC20(_usdt);
        operator = _operator;
    }

    // ──────────────────────────────────────────────────────────────────────────
    // Modifiers
    // ──────────────────────────────────────────────────────────────────────────

    modifier onlyOperator() {
        require(msg.sender == operator, "AutoScoutVault: caller is not the operator");
        _;
    }

    // ──────────────────────────────────────────────────────────────────────────
    // External — User actions
    // ──────────────────────────────────────────────────────────────────────────

    /**
     * @notice Deposit USDT into the vault.
     * @param amount Amount of USDT to deposit.
     */
    function deposit(uint256 amount) external {
        require(amount > 0, "AutoScoutVault: zero deposit");
        usdt.safeTransferFrom(msg.sender, address(this), amount);
        deposits[msg.sender] += amount;
        emit Deposited(msg.sender, amount);
    }

    /**
     * @notice Withdraw USDT from the vault.
     * @param amount Amount of USDT to withdraw.
     */
    function withdraw(uint256 amount) external {
        require(amount > 0, "AutoScoutVault: zero withdraw");
        require(deposits[msg.sender] >= amount, "AutoScoutVault: insufficient balance");
        deposits[msg.sender] -= amount;
        usdt.safeTransfer(msg.sender, amount);
        emit Withdrawn(msg.sender, amount);
    }

    /**
     * @notice Configure auto-invest settings.
     * @param dailyBudget Maximum USDT the agent can spend per day.
     * @param maxPerTrade Maximum USDT per single trade.
     * @param minVibeScore Minimum vibe score to trigger an investment (0-100).
     * @param active Whether auto-invest is enabled.
     */
    function configure(
        uint256 dailyBudget,
        uint256 maxPerTrade,
        uint8 minVibeScore,
        bool active
    ) external {
        require(minVibeScore <= 100, "AutoScoutVault: invalid min vibe score");
        require(maxPerTrade <= dailyBudget, "AutoScoutVault: maxPerTrade exceeds dailyBudget");

        userConfigs[msg.sender] = UserConfig({
            dailyBudget: dailyBudget,
            maxPerTrade: maxPerTrade,
            minVibeScore: minVibeScore,
            active: active
        });

        emit ConfigUpdated(msg.sender, dailyBudget, maxPerTrade, minVibeScore, active);
    }

    // ──────────────────────────────────────────────────────────────────────────
    // External — Operator actions
    // ──────────────────────────────────────────────────────────────────────────

    /**
     * @notice Execute an investment on behalf of a user.
     * @param user The user whose funds to invest.
     * @param tokenAddress The token being purchased.
     * @param usdtAmount Amount of USDT to invest.
     * @param vibeScore The vibe score that triggered this investment.
     */
    function executeInvestment(
        address user,
        address tokenAddress,
        uint256 usdtAmount,
        uint256 vibeScore
    ) external onlyOperator {
        require(user != address(0), "AutoScoutVault: zero user address");
        require(tokenAddress != address(0), "AutoScoutVault: zero token address");
        require(usdtAmount > 0, "AutoScoutVault: zero amount");

        UserConfig storage config = userConfigs[user];
        require(config.active, "AutoScoutVault: user auto-invest not active");
        require(vibeScore >= config.minVibeScore, "AutoScoutVault: vibe score too low");
        require(usdtAmount <= config.maxPerTrade, "AutoScoutVault: exceeds max per trade");
        require(deposits[user] >= usdtAmount, "AutoScoutVault: insufficient user balance");

        // Check daily budget
        _checkAndUpdateDailySpend(user, usdtAmount);

        // Deduct from user balance
        deposits[user] -= usdtAmount;

        // Record investment
        uint256 investmentId = investments.length;
        investments.push(Investment({
            user: user,
            tokenAddress: tokenAddress,
            usdtAmount: usdtAmount,
            timestamp: block.timestamp,
            vibeScore: vibeScore
        }));
        investmentsByUser[user].push(investmentId);

        emit InvestmentExecuted(investmentId, user, tokenAddress, usdtAmount, vibeScore);
    }

    // ──────────────────────────────────────────────────────────────────────────
    // External — Owner actions
    // ──────────────────────────────────────────────────────────────────────────

    /**
     * @notice Update the operator address.
     * @param newOperator The new operator address.
     */
    function setOperator(address newOperator) external onlyOwner {
        require(newOperator != address(0), "AutoScoutVault: zero operator address");
        emit OperatorUpdated(operator, newOperator);
        operator = newOperator;
    }

    // ──────────────────────────────────────────────────────────────────────────
    // External — Views
    // ──────────────────────────────────────────────────────────────────────────

    /**
     * @notice Get the USDT deposit balance for a user.
     */
    function getDeposit(address user) external view returns (uint256) {
        return deposits[user];
    }

    /**
     * @notice Get the user's auto-invest configuration.
     */
    function getUserConfig(address user) external view returns (UserConfig memory) {
        return userConfigs[user];
    }

    /**
     * @notice Get all investment IDs for a user.
     */
    function getUserInvestments(address user) external view returns (uint256[] memory) {
        return investmentsByUser[user];
    }

    /**
     * @notice Get an investment by ID.
     */
    function getInvestment(uint256 investmentId) external view returns (Investment memory) {
        require(investmentId < investments.length, "AutoScoutVault: invalid investment ID");
        return investments[investmentId];
    }

    /**
     * @notice Get the total number of investments.
     */
    function getTotalInvestments() external view returns (uint256) {
        return investments.length;
    }

    /**
     * @notice Get the remaining daily budget for a user.
     */
    function getRemainingDailyBudget(address user) external view returns (uint256) {
        UserConfig storage config = userConfigs[user];
        DailySpend storage spend = dailySpends[user];
        uint256 today = block.timestamp / 1 days;

        if (spend.resetDay != today) {
            return config.dailyBudget;
        }
        if (spend.amount >= config.dailyBudget) {
            return 0;
        }
        return config.dailyBudget - spend.amount;
    }

    // ──────────────────────────────────────────────────────────────────────────
    // Internal
    // ──────────────────────────────────────────────────────────────────────────

    function _checkAndUpdateDailySpend(address user, uint256 amount) internal {
        DailySpend storage spend = dailySpends[user];
        uint256 today = block.timestamp / 1 days;

        // Reset if new day
        if (spend.resetDay != today) {
            spend.amount = 0;
            spend.resetDay = today;
        }

        UserConfig storage config = userConfigs[user];
        require(
            spend.amount + amount <= config.dailyBudget,
            "AutoScoutVault: daily budget exceeded"
        );

        spend.amount += amount;
    }
}
