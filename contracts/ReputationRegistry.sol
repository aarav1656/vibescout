// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "@openzeppelin/contracts/access/Ownable.sol";

/**
 * @title ReputationRegistry
 * @notice Stores on-chain Vibe Scores posted by VibeScout agents for BNB Chain tokens.
 * @dev The operator (backend orchestrator) posts scores on behalf of scouts.
 *      Each score records the scout's sentiment, confidence, and whether the prediction was correct.
 */
contract ReputationRegistry is Ownable {
    // ──────────────────────────────────────────────────────────────────────────
    // Types
    // ──────────────────────────────────────────────────────────────────────────

    struct VibeScore {
        uint256 scoutTokenId;
        address tokenAddress;
        uint8 sentiment;       // 0-100 (0 = very bearish, 100 = very bullish)
        uint8 confidence;      // 0-100
        bool resolved;
        bool correct;
        string reasoning;
        uint256 postedAt;
        uint256 resolvedAt;
    }

    // ──────────────────────────────────────────────────────────────────────────
    // State
    // ──────────────────────────────────────────────────────────────────────────

    /// @notice Operator address authorized to post and resolve scores
    address public operator;

    /// @notice All scores ever posted
    VibeScore[] public allScores;

    /// @notice Token address → array of score indices
    mapping(address => uint256[]) public scoresByToken;

    /// @notice Scout token ID → array of score indices
    mapping(uint256 => uint256[]) public scoresByScout;

    // ──────────────────────────────────────────────────────────────────────────
    // Events
    // ──────────────────────────────────────────────────────────────────────────

    event ScorePosted(
        uint256 indexed scoreId,
        uint256 indexed scoutTokenId,
        address indexed tokenAddress,
        uint8 sentiment,
        uint8 confidence
    );

    event ScoreResolved(
        uint256 indexed scoreId,
        bool correct
    );

    event OperatorUpdated(address oldOperator, address newOperator);

    // ──────────────────────────────────────────────────────────────────────────
    // Constructor
    // ──────────────────────────────────────────────────────────────────────────

    constructor(address _operator) Ownable(msg.sender) {
        require(_operator != address(0), "ReputationRegistry: zero operator");
        operator = _operator;
    }

    // ──────────────────────────────────────────────────────────────────────────
    // Modifiers
    // ──────────────────────────────────────────────────────────────────────────

    modifier onlyOperator() {
        require(msg.sender == operator, "ReputationRegistry: caller is not the operator");
        _;
    }

    // ──────────────────────────────────────────────────────────────────────────
    // External — Operator actions
    // ──────────────────────────────────────────────────────────────────────────

    /**
     * @notice Post a new Vibe Score for a token.
     * @param scoutTokenId The VibeScoutNFA token ID of the scout posting the score.
     * @param tokenAddress The BNB Chain token being scored.
     * @param sentiment Sentiment score 0-100.
     * @param confidence Confidence level 0-100.
     * @param reasoning Off-chain reasoning summary.
     * @return scoreId The index of the newly created score.
     */
    function postScore(
        uint256 scoutTokenId,
        address tokenAddress,
        uint8 sentiment,
        uint8 confidence,
        string calldata reasoning
    ) external onlyOperator returns (uint256 scoreId) {
        require(tokenAddress != address(0), "ReputationRegistry: zero token address");
        require(sentiment <= 100, "ReputationRegistry: invalid sentiment");
        require(confidence <= 100, "ReputationRegistry: invalid confidence");

        scoreId = allScores.length;

        allScores.push(VibeScore({
            scoutTokenId: scoutTokenId,
            tokenAddress: tokenAddress,
            sentiment: sentiment,
            confidence: confidence,
            resolved: false,
            correct: false,
            reasoning: reasoning,
            postedAt: block.timestamp,
            resolvedAt: 0
        }));

        scoresByToken[tokenAddress].push(scoreId);
        scoresByScout[scoutTokenId].push(scoreId);

        emit ScorePosted(scoreId, scoutTokenId, tokenAddress, sentiment, confidence);
    }

    /**
     * @notice Resolve a previously posted score as correct or incorrect.
     * @param scoreId The index of the score to resolve.
     * @param correct Whether the prediction was correct.
     */
    function resolveScore(uint256 scoreId, bool correct) external onlyOperator {
        require(scoreId < allScores.length, "ReputationRegistry: invalid score ID");
        VibeScore storage score = allScores[scoreId];
        require(!score.resolved, "ReputationRegistry: already resolved");

        score.resolved = true;
        score.correct = correct;
        score.resolvedAt = block.timestamp;

        emit ScoreResolved(scoreId, correct);
    }

    // ──────────────────────────────────────────────────────────────────────────
    // External — Owner actions
    // ──────────────────────────────────────────────────────────────────────────

    /**
     * @notice Update the operator address.
     * @param newOperator The new operator address.
     */
    function setOperator(address newOperator) external onlyOwner {
        require(newOperator != address(0), "ReputationRegistry: zero operator");
        emit OperatorUpdated(operator, newOperator);
        operator = newOperator;
    }

    // ──────────────────────────────────────────────────────────────────────────
    // External — Views
    // ──────────────────────────────────────────────────────────────────────────

    /**
     * @notice Get total number of scores posted.
     */
    function getTotalScores() external view returns (uint256) {
        return allScores.length;
    }

    /**
     * @notice Get all score IDs for a specific token.
     */
    function getScoresByToken(address tokenAddress) external view returns (uint256[] memory) {
        return scoresByToken[tokenAddress];
    }

    /**
     * @notice Get all score IDs for a specific scout.
     */
    function getScoresByScout(uint256 scoutTokenId) external view returns (uint256[] memory) {
        return scoresByScout[scoutTokenId];
    }

    /**
     * @notice Get the full VibeScore struct for a score ID.
     */
    function getScore(uint256 scoreId) external view returns (VibeScore memory) {
        require(scoreId < allScores.length, "ReputationRegistry: invalid score ID");
        return allScores[scoreId];
    }

    /**
     * @notice Calculate the accuracy (in basis points) for a scout based on resolved scores.
     * @param scoutTokenId The scout token ID.
     * @return accuracyBps Accuracy in basis points (e.g. 7500 = 75%).
     * @return totalResolved Number of resolved scores.
     * @return totalCorrect Number of correct predictions.
     */
    function getScoutAccuracy(uint256 scoutTokenId)
        external
        view
        returns (uint256 accuracyBps, uint256 totalResolved, uint256 totalCorrect)
    {
        uint256[] storage ids = scoresByScout[scoutTokenId];
        for (uint256 i = 0; i < ids.length; i++) {
            VibeScore storage score = allScores[ids[i]];
            if (score.resolved) {
                totalResolved++;
                if (score.correct) {
                    totalCorrect++;
                }
            }
        }
        if (totalResolved == 0) {
            return (0, 0, 0);
        }
        accuracyBps = (totalCorrect * 10_000) / totalResolved;
    }
}
