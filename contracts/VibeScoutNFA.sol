// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "@openzeppelin/contracts/token/ERC721/ERC721.sol";
import "@openzeppelin/contracts/token/ERC721/extensions/ERC721URIStorage.sol";
import "@openzeppelin/contracts/access/Ownable.sol";

/**
 * @title VibeScoutNFA
 * @notice Non-Fungible Agent (BAP-578 standard) representing an AI Token Launch Intelligence Agent on BNB Chain.
 * @dev Each address may mint exactly one Scout NFT. The owner (backend / orchestrator) can update
 *      on-chain performance stats (analyses, predictions, PnL) to build a verifiable track record.
 */
contract VibeScoutNFA is ERC721, ERC721URIStorage, Ownable {
    // ──────────────────────────────────────────────────────────────────────────
    // Types
    // ──────────────────────────────────────────────────────────────────────────

    enum AnalysisStyle {
        Conservative,
        Balanced,
        Aggressive
    }

    struct ScoutProfile {
        address owner;
        AnalysisStyle style;
        uint8 riskTolerance; // 1-100
        uint256 totalAnalyses;
        uint256 correctPredictions;
        uint256 totalInvested;
        int256 totalPnL;
        uint256 createdAt;
    }

    // ──────────────────────────────────────────────────────────────────────────
    // State
    // ──────────────────────────────────────────────────────────────────────────

    /// @notice Auto-incrementing token ID counter (starts at 1)
    uint256 private _nextTokenId;

    /// @notice Token ID → full Scout profile
    mapping(uint256 => ScoutProfile) public scoutProfiles;

    /// @notice Address → token ID (0 means no scout minted)
    mapping(address => uint256) public scoutByOwner;

    // ──────────────────────────────────────────────────────────────────────────
    // Events
    // ──────────────────────────────────────────────────────────────────────────

    event ScoutMinted(
        uint256 indexed tokenId,
        address indexed owner,
        AnalysisStyle style,
        uint8 riskTolerance
    );

    event ScoutStatsUpdated(
        uint256 indexed tokenId,
        uint256 newAnalyses,
        uint256 newCorrectPredictions
    );

    event ScoutPnLUpdated(
        uint256 indexed tokenId,
        int256 pnlDelta,
        int256 newTotalPnL
    );

    // ──────────────────────────────────────────────────────────────────────────
    // Constructor
    // ──────────────────────────────────────────────────────────────────────────

    constructor() ERC721("VibeScout Agent", "VSCOUT") Ownable(msg.sender) {
        _nextTokenId = 1;
    }

    // ──────────────────────────────────────────────────────────────────────────
    // External / Public — Minting
    // ──────────────────────────────────────────────────────────────────────────

    /**
     * @notice Mint a new Scout NFT for the caller. One per address.
     * @param style The analysis style for this scout agent.
     * @param riskTolerance Risk tolerance level (1-100).
     * @param metadataURI IPFS / HTTP URI pointing to the token metadata JSON.
     */
    function mintScout(
        AnalysisStyle style,
        uint8 riskTolerance,
        string calldata metadataURI
    ) external {
        require(scoutByOwner[msg.sender] == 0, "VibeScoutNFA: already minted");
        require(riskTolerance >= 1 && riskTolerance <= 100, "VibeScoutNFA: invalid risk tolerance");
        require(bytes(metadataURI).length > 0, "VibeScoutNFA: empty metadata URI");

        uint256 tokenId = _nextTokenId++;

        _safeMint(msg.sender, tokenId);
        _setTokenURI(tokenId, metadataURI);

        scoutProfiles[tokenId] = ScoutProfile({
            owner: msg.sender,
            style: style,
            riskTolerance: riskTolerance,
            totalAnalyses: 0,
            correctPredictions: 0,
            totalInvested: 0,
            totalPnL: 0,
            createdAt: block.timestamp
        });

        scoutByOwner[msg.sender] = tokenId;

        emit ScoutMinted(tokenId, msg.sender, style, riskTolerance);
    }

    // ──────────────────────────────────────────────────────────────────────────
    // External — Owner-only stats updates
    // ──────────────────────────────────────────────────────────────────────────

    /**
     * @notice Increment the analysis and correct-prediction counters for a scout.
     * @dev Only callable by the contract owner (backend orchestrator).
     * @param tokenId The scout token to update.
     * @param newAnalyses Number of new analyses to add.
     * @param newCorrect Number of new correct predictions to add.
     */
    function updateStats(
        uint256 tokenId,
        uint256 newAnalyses,
        uint256 newCorrect
    ) external onlyOwner {
        require(_ownerOf(tokenId) != address(0), "VibeScoutNFA: token does not exist");
        require(newCorrect <= newAnalyses, "VibeScoutNFA: correct > analyses");

        ScoutProfile storage profile = scoutProfiles[tokenId];
        profile.totalAnalyses += newAnalyses;
        profile.correctPredictions += newCorrect;

        emit ScoutStatsUpdated(tokenId, profile.totalAnalyses, profile.correctPredictions);
    }

    /**
     * @notice Update the PnL for a scout by a signed delta.
     * @dev Only callable by the contract owner (backend orchestrator).
     * @param tokenId The scout token to update.
     * @param pnlDelta Signed PnL change (positive = profit, negative = loss).
     */
    function updatePnL(uint256 tokenId, int256 pnlDelta) external onlyOwner {
        require(_ownerOf(tokenId) != address(0), "VibeScoutNFA: token does not exist");

        ScoutProfile storage profile = scoutProfiles[tokenId];
        profile.totalPnL += pnlDelta;

        emit ScoutPnLUpdated(tokenId, pnlDelta, profile.totalPnL);
    }

    // ──────────────────────────────────────────────────────────────────────────
    // External — Views
    // ──────────────────────────────────────────────────────────────────────────

    /**
     * @notice Returns the prediction accuracy for a scout in basis points (0-10 000).
     * @param tokenId The scout token to query.
     * @return accuracyBps Accuracy expressed in basis points (e.g., 7500 = 75.00%).
     */
    function getAccuracy(uint256 tokenId) external view returns (uint256 accuracyBps) {
        require(_ownerOf(tokenId) != address(0), "VibeScoutNFA: token does not exist");

        ScoutProfile storage profile = scoutProfiles[tokenId];
        if (profile.totalAnalyses == 0) {
            return 0;
        }
        accuracyBps = (profile.correctPredictions * 10_000) / profile.totalAnalyses;
    }

    /**
     * @notice Returns the full ScoutProfile for a given token.
     * @param tokenId The scout token to query.
     * @return The ScoutProfile struct.
     */
    function getScoutProfile(uint256 tokenId) external view returns (ScoutProfile memory) {
        require(_ownerOf(tokenId) != address(0), "VibeScoutNFA: token does not exist");
        return scoutProfiles[tokenId];
    }

    // ──────────────────────────────────────────────────────────────────────────
    // Overrides (ERC721 + ERC721URIStorage)
    // ──────────────────────────────────────────────────────────────────────────

    /**
     * @dev See {IERC721Metadata-tokenURI}. Delegates to ERC721URIStorage.
     */
    function tokenURI(uint256 tokenId)
        public
        view
        override(ERC721, ERC721URIStorage)
        returns (string memory)
    {
        return super.tokenURI(tokenId);
    }

    /**
     * @dev See {IERC165-supportsInterface}. Merges ERC721 + ERC721URIStorage.
     */
    function supportsInterface(bytes4 interfaceId)
        public
        view
        override(ERC721, ERC721URIStorage)
        returns (bool)
    {
        return super.supportsInterface(interfaceId);
    }
}
