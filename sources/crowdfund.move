module crowdfunding::crowdfunding {
    use std::string::{Self, String};
    use std::signer;
    use std::error;
    use std::vector;
    use aptos_framework::timestamp;
    use aptos_framework::event;
    //use aptos_framework::account;
    //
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

    //
    // Structs
    //

    /// Represents a single donation made to a campaign
    struct Donation has store, copy, drop {
        donor_wallet: address,
        campaign_id: u64,
        amount_in_inr: u64,
        timestamp: u64,
        verification_code: String,
    }

    /// Represents a single crowdfunding campaign
    struct Campaign has store, copy, drop {
        campaign_id: u64,
        title: String,
        description: String,
        goal_amount_in_inr: u64,
        amount_raised: u64,
        deadline: u64, // Unix timestamp in seconds
        organizer_wallet: address,
        is_active: bool,
    }

    /// Global storage resource that holds all campaigns, donations, and counters
    struct CrowdfundingData has key {
        // Campaign storage
        campaigns: Table<u64, Campaign>,
        campaign_counter: u64,
        
        // Donation storage - maps campaign_id to vector of donations
        campaign_donations: Table<u64, vector<Donation>>,
        
        // Event handles
        campaign_created_events: event::EventHandle<CampaignCreated>,
        donation_received_events: event::EventHandle<DonationReceived>,
    }

    //
    // Events
    //

    struct CampaignCreated has store, drop {
        campaign_id: u64,
        title: String,
        goal_amount_in_inr: u64,
        deadline: u64,
        organizer_wallet: address,
    }

    struct DonationReceived has store, drop {
        donor_wallet: address,
        campaign_id: u64,
        amount_in_inr: u64,
        timestamp: u64,
        verification_code: String,
    }

    //
    // Initialization function
    //

    /// Initialize the crowdfunding module
    /// This function sets up the global storage for campaigns and donations
    /// Must be called by the module publisher to initialize the system
    public entry fun initialize(admin: &signer) {
        let admin_addr = signer::address_of(admin);
        
        // Ensure this is called only once
        assert!(!exists<CrowdfundingData>(admin_addr), E_RESOURCE_NOT_FOUND);

        let crowdfunding_data = CrowdfundingData {
            campaigns: table::new(),
            campaign_counter: 0,
            campaign_donations: table::new(),
            campaign_created_events: account::new_event_handle<CampaignCreated>(admin),
            donation_received_events: account::new_event_handle<DonationReceived>(admin),
        };
        
        move_to(admin, crowdfunding_data);
    }

    //
    // Campaign Management Functions
    //

    /// Create a new crowdfunding campaign
    /// 
    /// Parameters:
    /// - organizer: The signer creating the campaign (becomes the organizer)
    /// - admin_addr: Address where the CrowdfundingData resource is stored
    /// - title: Campaign title (must be non-empty)
    /// - description: Campaign description (must be non-empty)
    /// - goal_amount_in_inr: Target amount to raise in INR (must be > 0)
    /// - deadline: Campaign deadline as Unix timestamp in seconds (must be in future)
    ///
    /// Emits: CampaignCreated event
    public entry fun create_campaign(
        organizer: &signer,
        admin_addr: address,
        title: String,
        description: String,
        goal_amount_in_inr: u64,
        deadline: u64,
    ) acquires CrowdfundingData {
        // Validate inputs
        assert!(string::length(&title) > 0, E_EMPTY_TITLE);
        assert!(string::length(&description) > 0, E_EMPTY_DESCRIPTION);
        assert!(goal_amount_in_inr > 0, E_INVALID_GOAL_AMOUNT);
        
        // Check if deadline is in the future
        let current_time = timestamp::now_seconds();
        assert!(deadline > current_time, E_INVALID_DEADLINE);

        // Get the organizer's address (immutable once set)
        let organizer_wallet = signer::address_of(organizer);

        // Access the global crowdfunding data
        assert!(exists<CrowdfundingData>(admin_addr), E_RESOURCE_NOT_FOUND);
        let crowdfunding_data = borrow_global_mut<CrowdfundingData>(admin_addr);

        // Generate unique campaign ID
        let campaign_id = crowdfunding_data.campaign_counter;
        crowdfunding_data.campaign_counter = crowdfunding_data.campaign_counter + 1;

        // Create the campaign struct
        let campaign = Campaign {
            campaign_id,
            title,
            description,
            goal_amount_in_inr,
            amount_raised: 0, // Initially 0
            deadline,
            organizer_wallet, // Immutable once set
            is_active: true,
        };

        // Store the campaign in the table
        table::add(&mut crowdfunding_data.campaigns, campaign_id, campaign);

        // Initialize empty donations vector for this campaign
        table::add(&mut crowdfunding_data.campaign_donations, campaign_id, vector::empty<Donation>());

        // Emit the CampaignCreated event
        event::emit_event(&mut crowdfunding_data.campaign_created_events, CampaignCreated {
            campaign_id,
            title: campaign.title,
            goal_amount_in_inr,
            deadline,
            organizer_wallet,
        });
    }

    //
    // Donation Functions
    //

    /// Make a donation to a specific campaign
    /// 
    /// Parameters:
    /// - donor: The signer making the donation
    /// - admin_addr: Address where the CrowdfundingData resource is stored
    /// - campaign_id: ID of the campaign to donate to
    /// - amount_in_inr: Amount to donate in INR (must be > 0)
    ///
    /// Emits: DonationReceived event
    /// Generates: Unique verification code for the donation
    public entry fun donate_to_campaign(
        donor: &signer,
        admin_addr: address,
        campaign_id: u64,
        amount_in_inr: u64,
    ) acquires CrowdfundingData {
        // Validate donation amount
        assert!(amount_in_inr > 0, E_INVALID_DONATION_AMOUNT);

        // Get donor address
        let donor_wallet = signer::address_of(donor);
        let current_time = timestamp::now_seconds();

        // Access the global crowdfunding data
        assert!(exists<CrowdfundingData>(admin_addr), E_RESOURCE_NOT_FOUND);
        let crowdfunding_data = borrow_global_mut<CrowdfundingData>(admin_addr);

        // Check if campaign exists
        assert!(table::contains(&crowdfunding_data.campaigns, campaign_id), E_CAMPAIGN_NOT_FOUND);
        
        // Get campaign and validate it's active and not expired
        let campaign = table::borrow_mut(&mut crowdfunding_data.campaigns, campaign_id);
        assert!(campaign.is_active, E_CAMPAIGN_INACTIVE);
        assert!(current_time < campaign.deadline, E_CAMPAIGN_EXPIRED);

        // Generate verification code
        let verification_code = generate_verification_code(donor_wallet, campaign_id, current_time);

        // Create donation record
        let donation = Donation {
            donor_wallet,
            campaign_id,
            amount_in_inr,
            timestamp: current_time,
            verification_code,
        };

        // Update campaign's amount raised
        campaign.amount_raised = campaign.amount_raised + amount_in_inr;

        // Store donation record
        let donations_vec = table::borrow_mut(&mut crowdfunding_data.campaign_donations, campaign_id);
        vector::push_back(donations_vec, donation);

        // Emit DonationReceived event
        event::emit_event(&mut crowdfunding_data.donation_received_events, DonationReceived {
            donor_wallet,
            campaign_id,
            amount_in_inr,
            timestamp: current_time,
            verification_code: donation.verification_code,
        });
    }

    //
    // Utility Functions
    //

    /// Generate a pseudo-random verification code using donor address, campaign ID, and timestamp
    /// Takes the hash of the combined data and returns first 8 characters as verification code
    fun generate_verification_code(donor_wallet: address, campaign_id: u64, timestamp: u64): String {
        // Create a seed by combining donor address, campaign_id, and timestamp
        let seed_data = vector::empty<u8>();
        
        // Add donor address to seed
        let donor_bytes = bcs::to_bytes(&donor_wallet);
        vector::append(&mut seed_data, donor_bytes);
        
        // Add campaign_id to seed
        let campaign_bytes = bcs::to_bytes(&campaign_id);
        vector::append(&mut seed_data, campaign_bytes);
        
        // Add timestamp to seed
        let timestamp_bytes = bcs::to_bytes(&timestamp);
        vector::append(&mut seed_data, timestamp_bytes);
        
        // Hash the seed data
        let hash_bytes = aptos_hash::keccak256(seed_data);
        
        // Convert first 4 bytes to hex string (8 characters)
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
    public fun get_campaign(admin_addr: address, campaign_id: u64): Campaign acquires CrowdfundingData {
        assert!(exists<CrowdfundingData>(admin_addr), E_RESOURCE_NOT_FOUND);
        let crowdfunding_data = borrow_global<CrowdfundingData>(admin_addr);
        
        assert!(table::contains(&crowdfunding_data.campaigns, campaign_id), E_CAMPAIGN_NOT_FOUND);
        *table::borrow(&crowdfunding_data.campaigns, campaign_id)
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

    //
    // Test Functions
    //

    #[test_only]
    use aptos_framework::account;

    #[test(admin = @0x123, organizer = @0x456, aptos_framework = @0x1)]
    /// Test successful campaign creation
    public entry fun test_create_campaign_success(admin: signer, organizer: signer, aptos_framework: signer) acquires CrowdfundingData {
        // Setup
        let admin_addr = signer::address_of(&admin);
        account::create_account_for_test(admin_addr);
        account::create_account_for_test(signer::address_of(&organizer));
        
        // Set up timestamp for testing using aptos_framework account
        timestamp::set_time_has_started_for_testing(&aptos_framework);
        timestamp::update_global_time_for_test_secs(1000);

        // Initialize the module
        initialize(&admin);

        // Create a campaign
        let title = string::utf8(b"Test Campaign");
        let description = string::utf8(b"This is a test campaign");
        let goal_amount = 100000; // 100,000 INR
        let deadline = 2000; // Future timestamp

        create_campaign(&organizer, admin_addr, title, description, goal_amount, deadline);

        // Verify campaign was created
        assert!(campaign_exists(admin_addr, 0), 1);
        
        let campaign = get_campaign(admin_addr, 0);
        assert!(campaign.campaign_id == 0, 2);
        assert!(campaign.title == title, 3);
        assert!(campaign.description == description, 4);
        assert!(campaign.goal_amount_in_inr == goal_amount, 5);
        assert!(campaign.amount_raised == 0, 6);
        assert!(campaign.deadline == deadline, 7);
        assert!(campaign.organizer_wallet == signer::address_of(&organizer), 8);
        assert!(campaign.is_active == true, 9);

        // Verify counter incremented
        assert!(get_campaign_counter(admin_addr) == 1, 10);
        
        // Verify donations vector was initialized
        assert!(get_donation_count(admin_addr, 0) == 0, 11);
    }

    #[test(admin = @0x123, organizer = @0x456, aptos_framework = @0x1)]
    #[expected_failure(abort_code = 1, location = Self)] // E_INVALID_GOAL_AMOUNT
    /// Test campaign creation fails with invalid goal amount (0)
    public entry fun test_create_campaign_invalid_goal_amount(admin: signer, organizer: signer, aptos_framework: signer) acquires CrowdfundingData {
        // Setup
        let admin_addr = signer::address_of(&admin);
        account::create_account_for_test(admin_addr);
        account::create_account_for_test(signer::address_of(&organizer));
        
        timestamp::set_time_has_started_for_testing(&aptos_framework);
        timestamp::update_global_time_for_test_secs(1000);

        initialize(&admin);

        // Try to create campaign with goal_amount = 0 (should fail)
        let title = string::utf8(b"Test Campaign");
        let description = string::utf8(b"This is a test campaign");
        let goal_amount = 0; // Invalid: should be > 0
        let deadline = 2000;

        create_campaign(&organizer, admin_addr, title, description, goal_amount, deadline);
    }

    #[test(admin = @0x123, organizer = @0x456, aptos_framework = @0x1)]
    #[expected_failure(abort_code = 2, location = Self)] // E_INVALID_DEADLINE
    /// Test campaign creation fails with deadline in the past
    public entry fun test_create_campaign_invalid_deadline(admin: signer, organizer: signer, aptos_framework: signer) acquires CrowdfundingData {
        // Setup
        let admin_addr = signer::address_of(&admin);
        account::create_account_for_test(admin_addr);
        account::create_account_for_test(signer::address_of(&organizer));
        
        timestamp::set_time_has_started_for_testing(&aptos_framework);
        timestamp::update_global_time_for_test_secs(1000);

        initialize(&admin);

        // Try to create campaign with deadline in the past (should fail)
        let title = string::utf8(b"Test Campaign");
        let description = string::utf8(b"This is a test campaign");
        let goal_amount = 100000;
        let deadline = 500; // Past timestamp (current is 1000)

        create_campaign(&organizer, admin_addr, title, description, goal_amount, deadline);
    }

    #[test(admin = @0x123, organizer = @0x456, donor = @0x789, aptos_framework = @0x1)]
    /// Test successful donation to active campaign
    public entry fun test_donate_success(admin: signer, organizer: signer, donor: signer, aptos_framework: signer) acquires CrowdfundingData {
        // Setup
        let admin_addr = signer::address_of(&admin);
        let donor_addr = signer::address_of(&donor);
        account::create_account_for_test(admin_addr);
        account::create_account_for_test(signer::address_of(&organizer));
        account::create_account_for_test(donor_addr);
        
        timestamp::set_time_has_started_for_testing(&aptos_framework);
        timestamp::update_global_time_for_test_secs(1000);

        initialize(&admin);

        // Create a campaign
        create_campaign(
            &organizer, 
            admin_addr, 
            string::utf8(b"Test Campaign"), 
            string::utf8(b"Test Description"), 
            100000, 
            2000
        );

        // Make a donation
        let donation_amount = 5000;
        donate_to_campaign(&donor, admin_addr, 0, donation_amount);

        // Verify donation was recorded
        let campaign = get_campaign(admin_addr, 0);
        assert!(campaign.amount_raised == donation_amount, 1);

        let donations = get_campaign_donations(admin_addr, 0);
        assert!(vector::length(&donations) == 1, 2);

        let donation = vector::borrow(&donations, 0);
        assert!(donation.donor_wallet == donor_addr, 3);
        assert!(donation.campaign_id == 0, 4);
        assert!(donation.amount_in_inr == donation_amount, 5);
        assert!(donation.timestamp == 1000, 6);
        assert!(string::length(&donation.verification_code) == 8, 7); // 8-character hex string
    }

    #[test(admin = @0x123, organizer = @0x456, donor = @0x789, aptos_framework = @0x1)]
    #[expected_failure(abort_code = 7, location = Self)] // E_INVALID_DONATION_AMOUNT
    /// Test donation fails with invalid amount (0)
    public entry fun test_donate_invalid_amount(admin: signer, organizer: signer, donor: signer, aptos_framework: signer) acquires CrowdfundingData {
        // Setup
        let admin_addr = signer::address_of(&admin);
        account::create_account_for_test(admin_addr);
        account::create_account_for_test(signer::address_of(&organizer));
        account::create_account_for_test(signer::address_of(&donor));
        
        timestamp::set_time_has_started_for_testing(&aptos_framework);
        timestamp::update_global_time_for_test_secs(1000);

        initialize(&admin);

        // Create a valid campaign first
        create_campaign(
            &organizer, 
            admin_addr, 
            string::utf8(b"Test Campaign"), 
            string::utf8(b"Test Description"), 
            100000, 
            2000
        );

        // Try to donate with amount = 0 (should fail)
        donate_to_campaign(&donor, admin_addr, 0, 0);
    }

    #[test(admin = @0x123, organizer = @0x456, donor = @0x789, aptos_framework = @0x1)]
    #[expected_failure(abort_code = 9, location = Self)] // E_CAMPAIGN_EXPIRED
    /// Test donation fails to expired campaign
    public entry fun test_donate_to_expired_campaign(admin: signer, organizer: signer, donor: signer, aptos_framework: signer) acquires CrowdfundingData {
        // Setup
        let admin_addr = signer::address_of(&admin);
        account::create_account_for_test(admin_addr);
        account::create_account_for_test(signer::address_of(&organizer));
        account::create_account_for_test(signer::address_of(&donor));
        
        timestamp::set_time_has_started_for_testing(&aptos_framework);
        timestamp::update_global_time_for_test_secs(1000);

        initialize(&admin);

        // Create a campaign with deadline at 1500
        create_campaign(
            &organizer, 
            admin_addr, 
            string::utf8(b"Test Campaign"), 
            string::utf8(b"Test Description"), 
            100000, 
            1500
        );

        // Move time past deadline
        timestamp::update_global_time_for_test_secs(2000);

        // Try to donate to expired campaign (should fail)
        donate_to_campaign(&donor, admin_addr, 0, 1000);
    }

    #[test(admin = @0x123, organizer = @0x456, donor1 = @0x789, donor2 = @0xABC, aptos_framework = @0x1)]
    /// Test multiple donations and verification code uniqueness
    public entry fun test_multiple_donations(admin: signer, organizer: signer, donor1: signer, donor2: signer, aptos_framework: signer) acquires CrowdfundingData {
        // Setup
        let admin_addr = signer::address_of(&admin);
        account::create_account_for_test(admin_addr);
        account::create_account_for_test(signer::address_of(&organizer));
        account::create_account_for_test(signer::address_of(&donor1));
        account::create_account_for_test(signer::address_of(&donor2));
        
        timestamp::set_time_has_started_for_testing(&aptos_framework);
        timestamp::update_global_time_for_test_secs(1000);

        initialize(&admin);

        // Create a campaign
        create_campaign(
            &organizer, 
            admin_addr, 
            string::utf8(b"Test Campaign"), 
            string::utf8(b"Test Description"), 
            100000, 
            3000
        );

        // First donation
        donate_to_campaign(&donor1, admin_addr, 0, 2000);
        
        // Move time forward for second donation
        timestamp::update_global_time_for_test_secs(1500);
        
        // Second donation
        donate_to_campaign(&donor2, admin_addr, 0, 3000);

        // Verify campaign total
        let campaign = get_campaign(admin_addr, 0);
        assert!(campaign.amount_raised == 5000, 1);

        // Verify both donations recorded
        let donations = get_campaign_donations(admin_addr, 0);
        assert!(vector::length(&donations) == 2, 2);

        let donation1 = vector::borrow(&donations, 0);
        let donation2 = vector::borrow(&donations, 1);

        // Verify different verification codes
        assert!(donation1.verification_code != donation2.verification_code, 3);
        
        // Verify donation details
        assert!(donation1.amount_in_inr == 2000, 4);
        assert!(donation2.amount_in_inr == 3000, 5);
        assert!(donation1.timestamp == 1000, 6);
        assert!(donation2.timestamp == 1500, 7);
    }
}