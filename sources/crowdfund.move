module crowdfunding::crowdfunding {
    use std::string::{Self, String};
    use std::signer;
    use std::vector;
    use aptos_framework::timestamp;
    use aptos_framework::event;
    use aptos_framework::account;
    use aptos_framework::coin;
    use aptos_framework::aptos_coin::AptosCoin;
    use aptos_framework::resource_account;
    use aptos_std::table::{Self, Table};
    use std::bcs;
    use aptos_std::aptos_hash;
    
    //
    // Error codes
    //
    
    /// Goal amount must be greater than 0
    const E_INVALID_GOAL_AMOUNT: u64 = 1;
    /// Deadline must be in the future
    const E_INVALID_DEADLINE: u64 = 2;
    /// Title cannot be empty
    const E_EMPTY_TITLE: u64 = 3;
    /// Description cannot be empty
    const E_EMPTY_DESCRIPTION: u64 = 4;
    /// Campaign does not exist
    const E_CAMPAIGN_NOT_FOUND: u64 = 5;
    /// Resource not found at address
    const E_RESOURCE_NOT_FOUND: u64 = 6;
    /// Donation amount must be greater than 0
    const E_INVALID_DONATION_AMOUNT: u64 = 7;
    /// Campaign is not active
    const E_CAMPAIGN_INACTIVE: u64 = 8;
    /// Campaign has expired (deadline passed)
    const E_CAMPAIGN_EXPIRED: u64 = 9;
    /// Not authorized (only admin or organizer)
    const E_NOT_AUTHORIZED: u64 = 10;
    /// Campaign is pending verification
    const E_CAMPAIGN_PENDING: u64 = 11;
    /// Campaign already verified
    const E_CAMPAIGN_ALREADY_VERIFIED: u64 = 12;
    /// Campaign rejected
    const E_CAMPAIGN_REJECTED: u64 = 13;
    /// Goal not reached for fund claim
    const E_GOAL_NOT_REACHED: u64 = 14;
    /// Funds already claimed
    const E_FUNDS_ALREADY_CLAIMED: u64 = 15;
    /// No donation found for refund
    const E_NO_DONATION_FOUND: u64 = 16;
    /// Insufficient funds in vault
    const E_INSUFFICIENT_VAULT_FUNDS: u64 = 17;

    //
    // Campaign Status Constants
    //
    const CAMPAIGN_PENDING: u8 = 0;     // Waiting for admin verification
    const CAMPAIGN_ACTIVE: u8 = 1;      // Verified and accepting donations
    const CAMPAIGN_SUCCESSFUL: u8 = 2;  // Goal reached, funds claimable
    const CAMPAIGN_FAILED: u8 = 3;      // Deadline passed, goal not reached
    const CAMPAIGN_CLOSED: u8 = 4;      // Funds claimed or refunded
    const CAMPAIGN_REJECTED: u8 = 5;    // Admin rejected the campaign

    //
    // Structs
    //

    /// Represents a single donation made to a campaign
    struct Donation has store, copy, drop {
        donor_wallet: address,
        campaign_id: u64,
        amount_in_apt: u64,
        timestamp: u64,
        verification_code: String,
        refunded: bool,
    }

    /// Represents a single crowdfunding campaign
    struct Campaign has store {
        campaign_id: u64,
        title: String,
        description: String,
        goal_amount_in_apt: u64,
        amount_raised: u64,
        deadline: u64,
        organizer_wallet: address,
        status: u8,
        
        // Vault-specific fields for token management
        vault_address: address,
        vault_signer_cap: account::SignerCapability,
        
        // Admin verification
        admin_verified: bool,
        verification_timestamp: u64,
        funds_claimed: bool,
    }

    /// Global storage resource that holds all campaigns, donations, and counters
    struct CrowdfundingData has key {
        // Campaign storage - FIXED: Store Campaign directly, not CampaignInfo
        campaigns: Table<u64, Campaign>,
        campaign_counter: u64,
        
        // Donation storage - maps campaign_id to vector of donations
        campaign_donations: Table<u64, vector<Donation>>,
        
        // Admin address for verification
        admin_address: address,
        
        // Event handles
        campaign_created_events: event::EventHandle<CampaignCreated>,
        campaign_verified_events: event::EventHandle<CampaignVerified>,
        donation_received_events: event::EventHandle<DonationReceived>,
        funds_claimed_events: event::EventHandle<FundsClaimed>,
        refund_claimed_events: event::EventHandle<RefundClaimed>,
    }

    //
    // Events
    //

    struct CampaignCreated has store, drop {
        campaign_id: u64,
        title: String,
        goal_amount_in_apt: u64,
        deadline: u64,
        organizer_wallet: address,
        vault_address: address,
    }

    struct CampaignVerified has store, drop {
        campaign_id: u64,
        admin_address: address,
        verified: bool,  // true for approved, false for rejected
        timestamp: u64,
    }

    struct DonationReceived has store, drop {
        donor_wallet: address,
        campaign_id: u64,
        amount_in_apt: u64,
        timestamp: u64,
        verification_code: String,
        vault_address: address,
    }

    struct FundsClaimed has store, drop {
        campaign_id: u64,
        organizer_wallet: address,
        amount: u64,
        timestamp: u64,
    }

    struct RefundClaimed has store, drop {
        campaign_id: u64,
        donor_wallet: address,
        amount: u64,
        timestamp: u64,
    }

    //
    // Initialization function
    //

    /// Initialize the crowdfunding module with admin address
    public entry fun initialize(admin: &signer) {
        let admin_addr = signer::address_of(admin);
        
        // Ensure this is called only once
        assert!(!exists<CrowdfundingData>(admin_addr), E_RESOURCE_NOT_FOUND);

        let crowdfunding_data = CrowdfundingData {
            campaigns: table::new(),
            campaign_counter: 0,
            campaign_donations: table::new(),
            admin_address: admin_addr,
            campaign_created_events: account::new_event_handle<CampaignCreated>(admin),
            campaign_verified_events: account::new_event_handle<CampaignVerified>(admin),
            donation_received_events: account::new_event_handle<DonationReceived>(admin),
            funds_claimed_events: account::new_event_handle<FundsClaimed>(admin),
            refund_claimed_events: account::new_event_handle<RefundClaimed>(admin),
        };
        
        move_to(admin, crowdfunding_data);
    }

    //
    // Campaign Management Functions
    //

    /// Create a new crowdfunding campaign (pending admin verification)
    public entry fun create_campaign(
        organizer: &signer,
        admin_addr: address,
        title: String,
        description: String,
        goal_amount_in_apt: u64,
        deadline: u64,
    ) acquires CrowdfundingData {
        // Validate inputs
        assert!(string::length(&title) > 0, E_EMPTY_TITLE);
        assert!(string::length(&description) > 0, E_EMPTY_DESCRIPTION);
        assert!(goal_amount_in_apt > 0, E_INVALID_GOAL_AMOUNT);
        
        // Check if deadline is in the future
        let current_time = timestamp::now_seconds();
        assert!(deadline > current_time, E_INVALID_DEADLINE);

        let organizer_wallet = signer::address_of(organizer);

        // Access the global crowdfunding data
        assert!(exists<CrowdfundingData>(admin_addr), E_RESOURCE_NOT_FOUND);
        let crowdfunding_data = borrow_global_mut<CrowdfundingData>(admin_addr);

        // Generate unique campaign ID
        let campaign_id = crowdfunding_data.campaign_counter;
        crowdfunding_data.campaign_counter = crowdfunding_data.campaign_counter + 1;

        // Create unique seed for the resource account (vault)
        let seed = vector::empty<u8>();
        vector::append(&mut seed, b"campaign_vault_");
        let id_bytes = bcs::to_bytes(&campaign_id);
        vector::append(&mut seed, id_bytes);

        // FIXED: Correct resource_account creation with optional_auth_key parameter
        let (vault_signer, vault_signer_cap) = account::create_resource_account(
            organizer, 
            seed
        );
        
        // Get the vault address
        let vault_address = signer::address_of(&vault_signer);
        
        // Register for AptosCoin
        coin::register<AptosCoin>(&vault_signer);

        // Create the campaign struct (initially pending verification)
        let campaign = Campaign {
            campaign_id,
            title: copy title,
            description,
            goal_amount_in_apt,
            amount_raised: 0,
            deadline,
            organizer_wallet,
            status: CAMPAIGN_PENDING,
            vault_address,
            vault_signer_cap,
            admin_verified: false,
            verification_timestamp: 0,
            funds_claimed: false,
        };

        // FIXED: Store Campaign directly in the table
        table::add(&mut crowdfunding_data.campaigns, campaign_id, campaign);

        // Initialize empty donations vector for this campaign
        table::add(&mut crowdfunding_data.campaign_donations, campaign_id, vector::empty<Donation>());

        // Emit the CampaignCreated event
        event::emit_event(&mut crowdfunding_data.campaign_created_events, CampaignCreated {
            campaign_id,
            title,
            goal_amount_in_apt,
            deadline,
            organizer_wallet,
            vault_address,
        });
    }

    /// Admin verifies a pending campaign (approve or reject)
    public entry fun verify_campaign(
        admin: &signer,
        admin_addr: address,
        campaign_id: u64,
        approve: bool,
    ) acquires CrowdfundingData {
        let admin_wallet = signer::address_of(admin);
        
        // Access the global crowdfunding data
        assert!(exists<CrowdfundingData>(admin_addr), E_RESOURCE_NOT_FOUND);
        let crowdfunding_data = borrow_global_mut<CrowdfundingData>(admin_addr);

        // Check if caller is admin
        assert!(admin_wallet == crowdfunding_data.admin_address, E_NOT_AUTHORIZED);

        // Check if campaign exists
        assert!(table::contains(&crowdfunding_data.campaigns, campaign_id), E_CAMPAIGN_NOT_FOUND);
        
        let campaign = table::borrow_mut(&mut crowdfunding_data.campaigns, campaign_id);
        
        // Check if campaign is pending verification
        assert!(campaign.status == CAMPAIGN_PENDING, E_CAMPAIGN_ALREADY_VERIFIED);

        let current_time = timestamp::now_seconds();

        if (approve) {
            // Approve the campaign
            campaign.status = CAMPAIGN_ACTIVE;
            campaign.admin_verified = true;
            campaign.verification_timestamp = current_time;
        } else {
            // Reject the campaign
            campaign.status = CAMPAIGN_REJECTED;
            campaign.admin_verified = false;
            campaign.verification_timestamp = current_time;
        };

        // Emit verification event
        event::emit_event(&mut crowdfunding_data.campaign_verified_events, CampaignVerified {
            campaign_id,
            admin_address: admin_wallet,
            verified: approve,
            timestamp: current_time,
        });
    }

    //
    // Donation Functions with Actual Token Transfer
    //

    /// Make a donation to a specific campaign (transfers APT tokens to campaign vault)
    public entry fun donate_to_campaign(
        donor: &signer,
        admin_addr: address,
        campaign_id: u64,
        amount_in_apt: u64,
    ) acquires CrowdfundingData {
        // Validate donation amount
        assert!(amount_in_apt > 0, E_INVALID_DONATION_AMOUNT);

        let donor_wallet = signer::address_of(donor);
        let current_time = timestamp::now_seconds();

        // Access the global crowdfunding data
        assert!(exists<CrowdfundingData>(admin_addr), E_RESOURCE_NOT_FOUND);
        let crowdfunding_data = borrow_global_mut<CrowdfundingData>(admin_addr);

        // Check if campaign exists
        assert!(table::contains(&crowdfunding_data.campaigns, campaign_id), E_CAMPAIGN_NOT_FOUND);
        
        let campaign = table::borrow_mut(&mut crowdfunding_data.campaigns, campaign_id);
        
        // Check if campaign is active and verified
        assert!(campaign.status == CAMPAIGN_ACTIVE, E_CAMPAIGN_INACTIVE);
        assert!(current_time < campaign.deadline, E_CAMPAIGN_EXPIRED);

        // ACTUAL TOKEN TRANSFER: Transfer APT from donor to campaign vault
        coin::transfer<AptosCoin>(donor, campaign.vault_address, amount_in_apt);

        // Generate verification code
        let verification_code = generate_verification_code(donor_wallet, campaign_id, current_time);

        // Create donation record
        let donation = Donation {
            donor_wallet,
            campaign_id,
            amount_in_apt,
            timestamp: current_time,
            verification_code,
            refunded: false,
        };

        // Update campaign's amount raised
        campaign.amount_raised = campaign.amount_raised + amount_in_apt;

        // Check if goal is reached
        if (campaign.amount_raised >= campaign.goal_amount_in_apt) {
            campaign.status = CAMPAIGN_SUCCESSFUL;
        };

        // Store donation record
        let donations_vec = table::borrow_mut(&mut crowdfunding_data.campaign_donations, campaign_id);
        vector::push_back(donations_vec, donation);

        // Emit DonationReceived event
        event::emit_event(&mut crowdfunding_data.donation_received_events, DonationReceived {
            donor_wallet,
            campaign_id,
            amount_in_apt,
            timestamp: current_time,
            verification_code: donation.verification_code,
            vault_address: campaign.vault_address,
        });
    }

    /// Organizer claims funds from successful campaign
    public entry fun claim_funds(
        organizer: &signer,
        admin_addr: address,
        campaign_id: u64,
    ) acquires CrowdfundingData {
        let organizer_wallet = signer::address_of(organizer);
        let current_time = timestamp::now_seconds();

        // Access the global crowdfunding data
        assert!(exists<CrowdfundingData>(admin_addr), E_RESOURCE_NOT_FOUND);
        let crowdfunding_data = borrow_global_mut<CrowdfundingData>(admin_addr);

        // Check if campaign exists
        assert!(table::contains(&crowdfunding_data.campaigns, campaign_id), E_CAMPAIGN_NOT_FOUND);
        
        let campaign = table::borrow_mut(&mut crowdfunding_data.campaigns, campaign_id);
        
        // Verify authorization
        assert!(campaign.organizer_wallet == organizer_wallet, E_NOT_AUTHORIZED);
        
        // Check campaign conditions
        assert!(current_time > campaign.deadline, E_CAMPAIGN_EXPIRED);
        assert!(campaign.amount_raised >= campaign.goal_amount_in_apt, E_GOAL_NOT_REACHED);
        assert!(!campaign.funds_claimed, E_FUNDS_ALREADY_CLAIMED);

        // Get vault balance
        let vault_balance = coin::balance<AptosCoin>(campaign.vault_address);
        assert!(vault_balance > 0, E_INSUFFICIENT_VAULT_FUNDS);

        // Transfer funds from vault to organizer
        let vault_signer = account::create_signer_with_capability(&campaign.vault_signer_cap);
        coin::transfer<AptosCoin>(&vault_signer, organizer_wallet, vault_balance);

        // Update campaign state
        campaign.funds_claimed = true;
        campaign.status = CAMPAIGN_CLOSED;

        // Emit funds claimed event
        event::emit_event(&mut crowdfunding_data.funds_claimed_events, FundsClaimed {
            campaign_id,
            organizer_wallet,
            amount: vault_balance,
            timestamp: current_time,
        });
    }

    /// Donor claims refund from failed campaign
    public entry fun claim_refund(
        donor: &signer,
        admin_addr: address,
        campaign_id: u64,
    ) acquires CrowdfundingData {
        let donor_wallet = signer::address_of(donor);
        let current_time = timestamp::now_seconds();

        // Access the global crowdfunding data
        assert!(exists<CrowdfundingData>(admin_addr), E_RESOURCE_NOT_FOUND);
        let crowdfunding_data = borrow_global_mut<CrowdfundingData>(admin_addr);

        // Check if campaign exists
        assert!(table::contains(&crowdfunding_data.campaigns, campaign_id), E_CAMPAIGN_NOT_FOUND);
        
        let campaign = table::borrow_mut(&mut crowdfunding_data.campaigns, campaign_id);
        
        // Check campaign conditions for refund
        assert!(current_time > campaign.deadline, E_CAMPAIGN_EXPIRED);
        assert!(campaign.amount_raised < campaign.goal_amount_in_apt, E_GOAL_NOT_REACHED);

        // Find donor's unreturned contributions
        let donations_vec = table::borrow_mut(&mut crowdfunding_data.campaign_donations, campaign_id);
        let donations_len = vector::length(donations_vec);
        let donation_index = 0;
        let found = false;
        let refund_amount = 0;

        while (donation_index < donations_len) {
            let donation = vector::borrow_mut(donations_vec, donation_index);
            if (donation.donor_wallet == donor_wallet && !donation.refunded) {
                donation.refunded = true;
                refund_amount = donation.amount_in_apt;
                found = true;
                break
            };
            donation_index = donation_index + 1;
        };

        assert!(found, E_NO_DONATION_FOUND);

        // Transfer refund from vault to donor
        let vault_signer = account::create_signer_with_capability(&campaign.vault_signer_cap);
        coin::transfer<AptosCoin>(&vault_signer, donor_wallet, refund_amount);

        // Update campaign status if needed
        if (campaign.status == CAMPAIGN_ACTIVE) {
            campaign.status = CAMPAIGN_FAILED;
        };

        // Emit refund claimed event
        event::emit_event(&mut crowdfunding_data.refund_claimed_events, RefundClaimed {
            campaign_id,
            donor_wallet,
            amount: refund_amount,
            timestamp: current_time,
        });
    }

    //
    // Utility Functions
    //

    /// Generate verification code
    fun generate_verification_code(donor_wallet: address, campaign_id: u64, timestamp: u64): String {
        let seed_data = vector::empty<u8>();
        
        let donor_bytes = bcs::to_bytes(&donor_wallet);
        vector::append(&mut seed_data, donor_bytes);
        
        let campaign_bytes = bcs::to_bytes(&campaign_id);
        vector::append(&mut seed_data, campaign_bytes);
        
        let timestamp_bytes = bcs::to_bytes(&timestamp);
        vector::append(&mut seed_data, timestamp_bytes);
        
        let hash_bytes = aptos_hash::keccak256(seed_data);
        
        let hex_chars = b"0123456789ABCDEF";
        let result = vector::empty<u8>();
        
        let i = 0;
        while (i < 4 && i < vector::length(&hash_bytes)) {
            let byte = *vector::borrow(&hash_bytes, i);
            let high_nibble = (byte >> 4) & 0xF;
            let low_nibble = byte & 0xF;
            
            vector::push_back(&mut result, *vector::borrow(&hex_chars, (high_nibble as u64)));
            vector::push_back(&mut result, *vector::borrow(&hex_chars, (low_nibble as u64)));
            i = i + 1;
        };
        
        string::utf8(result)
    }

    //
    // View Functions
    //

    /// Get campaign details by campaign_id
    public fun get_campaign(admin_addr: address, campaign_id: u64): (
        u64,      // campaign_id
        String,   // title
        String,   // description
        u64,      // goal_amount_in_apt
        u64,      // amount_raised
        u64,      // deadline
        address,  // organizer_wallet
        u8,       // status
        address,  // vault_address
        bool,     // admin_verified
        u64,      // verification_timestamp
        bool,     // funds_claimed
    ) acquires CrowdfundingData {
        assert!(exists<CrowdfundingData>(admin_addr), E_RESOURCE_NOT_FOUND);
        let crowdfunding_data = borrow_global<CrowdfundingData>(admin_addr);
        
        assert!(table::contains(&crowdfunding_data.campaigns, campaign_id), E_CAMPAIGN_NOT_FOUND);
        let campaign = table::borrow(&crowdfunding_data.campaigns, campaign_id);
        
        (
            campaign.campaign_id,
            campaign.title,
            campaign.description,
            campaign.goal_amount_in_apt,
            campaign.amount_raised,
            campaign.deadline,
            campaign.organizer_wallet,
            campaign.status,
            campaign.vault_address,
            campaign.admin_verified,
            campaign.verification_timestamp,
            campaign.funds_claimed,
        )
    }

    /// Get all pending campaigns for admin verification
    public fun get_pending_campaigns(admin_addr: address): vector<u64> acquires CrowdfundingData {
        assert!(exists<CrowdfundingData>(admin_addr), E_RESOURCE_NOT_FOUND);
        let crowdfunding_data = borrow_global<CrowdfundingData>(admin_addr);
        
        let pending_campaigns = vector::empty<u64>();
        let total_campaigns = crowdfunding_data.campaign_counter;
        let i = 0;

        while (i < total_campaigns) {
            if (table::contains(&crowdfunding_data.campaigns, i)) {
                let campaign = table::borrow(&crowdfunding_data.campaigns, i);
                if (campaign.status == CAMPAIGN_PENDING) {
                    vector::push_back(&mut pending_campaigns, i);
                };
            };
            i = i + 1;
        };

        pending_campaigns
    }

    /// Get vault balance for a campaign
    public fun get_vault_balance(admin_addr: address, campaign_id: u64): u64 acquires CrowdfundingData {
        assert!(exists<CrowdfundingData>(admin_addr), E_RESOURCE_NOT_FOUND);
        let crowdfunding_data = borrow_global<CrowdfundingData>(admin_addr);
        
        assert!(table::contains(&crowdfunding_data.campaigns, campaign_id), E_CAMPAIGN_NOT_FOUND);
        let campaign = table::borrow(&crowdfunding_data.campaigns, campaign_id);
        
        coin::balance<AptosCoin>(campaign.vault_address)
    }

    /// Get all donations for a specific campaign
    public fun get_campaign_donations(admin_addr: address, campaign_id: u64): vector<Donation> acquires CrowdfundingData {
        assert!(exists<CrowdfundingData>(admin_addr), E_RESOURCE_NOT_FOUND);
        let crowdfunding_data = borrow_global<CrowdfundingData>(admin_addr);
        
        assert!(table::contains(&crowdfunding_data.campaign_donations, campaign_id), E_CAMPAIGN_NOT_FOUND);
        *table::borrow(&crowdfunding_data.campaign_donations, campaign_id)
    }

    /// Get the current campaign counter value
    public fun get_campaign_counter(admin_addr: address): u64 acquires CrowdfundingData {
        assert!(exists<CrowdfundingData>(admin_addr), E_RESOURCE_NOT_FOUND);
        let crowdfunding_data = borrow_global<CrowdfundingData>(admin_addr);
        crowdfunding_data.campaign_counter
    }

    /// Check if a campaign exists
    public fun campaign_exists(admin_addr: address, campaign_id: u64): bool acquires CrowdfundingData {
        if (!exists<CrowdfundingData>(admin_addr)) {
            return false
        };
        let crowdfunding_data = borrow_global<CrowdfundingData>(admin_addr);
        table::contains(&crowdfunding_data.campaigns, campaign_id)
    }

    /// Get total number of donations for a campaign
    public fun get_donation_count(admin_addr: address, campaign_id: u64): u64 acquires CrowdfundingData {
        assert!(exists<CrowdfundingData>(admin_addr), E_RESOURCE_NOT_FOUND);
        let crowdfunding_data = borrow_global<CrowdfundingData>(admin_addr);
        
        if (!table::contains(&crowdfunding_data.campaign_donations, campaign_id)) {
            return 0
        };
        
        let donations = table::borrow(&crowdfunding_data.campaign_donations, campaign_id);
        vector::length(donations)
    }

    /// Check if donor can claim refund
    public fun can_claim_refund(admin_addr: address, campaign_id: u64, donor: address): bool acquires CrowdfundingData {
        if (!exists<CrowdfundingData>(admin_addr)) {
            return false
        };
        
        let crowdfunding_data = borrow_global<CrowdfundingData>(admin_addr);
        if (!table::contains(&crowdfunding_data.campaigns, campaign_id)) {
            return false
        };
        
        let campaign = table::borrow(&crowdfunding_data.campaigns, campaign_id);
        let current_time = timestamp::now_seconds();
        
        // Check conditions
        if (current_time <= campaign.deadline) return false;
        if (campaign.amount_raised >= campaign.goal_amount_in_apt) return false;

        // Check if donor has unreturned contributions
        if (!table::contains(&crowdfunding_data.campaign_donations, campaign_id)) {
            return false
        };
        
        let donations = table::borrow(&crowdfunding_data.campaign_donations, campaign_id);
        let donations_len = vector::length(donations);
        let  i = 0;

        while (i < donations_len) {
            let donation = vector::borrow(donations, i);
            if (donation.donor_wallet == donor && !donation.refunded) {
                return true
            };
            i = i + 1;
        };

        false
    }

    

}