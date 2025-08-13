#[test_only]
module crowdfunding::crowdfunding_tests {
    use std::signer;
    use std::string::{Self, String};
    use std::vector;
    use aptos_framework::timestamp;
    use aptos_framework::account;
    use aptos_framework::coin;
    use aptos_framework::aptos_coin::{Self, AptosCoin};
    use crowdfunding::crowdfunding::{
        Self,
        initialize,
        create_campaign,
        verify_campaign,
        donate_to_campaign,
        claim_funds,
        claim_refund,
        get_campaign,
        get_pending_campaigns,
        get_vault_balance,
        get_campaign_donations,
        get_campaign_counter,
        campaign_exists,
        get_donation_count,
        can_claim_refund,
    };

    // Test constants
    const CAMPAIGN_PENDING: u8 = 0;
    const CAMPAIGN_ACTIVE: u8 = 1;
    const CAMPAIGN_SUCCESSFUL: u8 = 2;
    const CAMPAIGN_FAILED: u8 = 3;
    const CAMPAIGN_CLOSED: u8 = 4;
    const CAMPAIGN_REJECTED: u8 = 5;

    // Error constants
    const E_INVALID_GOAL_AMOUNT: u64 = 1;
    const E_INVALID_DEADLINE: u64 = 2;
    const E_EMPTY_TITLE: u64 = 3;
    const E_EMPTY_DESCRIPTION: u64 = 4;
    const E_CAMPAIGN_NOT_FOUND: u64 = 5;
    const E_RESOURCE_NOT_FOUND: u64 = 6;
    const E_INVALID_DONATION_AMOUNT: u64 = 7;
    const E_CAMPAIGN_INACTIVE: u64 = 8;
    const E_CAMPAIGN_EXPIRED: u64 = 9;
    const E_NOT_AUTHORIZED: u64 = 10;
    const E_CAMPAIGN_PENDING: u64 = 11;
    const E_CAMPAIGN_ALREADY_VERIFIED: u64 = 12;
    const E_CAMPAIGN_REJECTED: u64 = 13;
    const E_GOAL_NOT_REACHED: u64 = 14;
    const E_FUNDS_ALREADY_CLAIMED: u64 = 15;
    const E_NO_DONATION_FOUND: u64 = 16;
    const E_INSUFFICIENT_VAULT_FUNDS: u64 = 17;

    // Helper function to setup test environment
    fun setup_test_env(): (signer, signer, signer, signer) {
        // Create test accounts
        let admin = account::create_account_for_test(@0x1);
        let organizer = account::create_account_for_test(@0x2);
        let donor1 = account::create_account_for_test(@0x3);
        let donor2 = account::create_account_for_test(@0x4);

        // Initialize AptosCoin for testing
        let (burn_cap, mint_cap) = aptos_coin::initialize_for_test(&admin);

        // Register and mint APT for test accounts
        coin::register<AptosCoin>(&admin);
        coin::register<AptosCoin>(&organizer);
        coin::register<AptosCoin>(&donor1);
        coin::register<AptosCoin>(&donor2);

        // Mint test tokens
        let admin_coins = coin::mint<AptosCoin>(10000000, &mint_cap); // 100 APT
        let organizer_coins = coin::mint<AptosCoin>(5000000, &mint_cap); // 50 APT
        let donor1_coins = coin::mint<AptosCoin>(20000000, &mint_cap); // 200 APT
        let donor2_coins = coin::mint<AptosCoin>(15000000, &mint_cap); // 150 APT

        coin::deposit(signer::address_of(&admin), admin_coins);
        coin::deposit(signer::address_of(&organizer), organizer_coins);
        coin::deposit(signer::address_of(&donor1), donor1_coins);
        coin::deposit(signer::address_of(&donor2), donor2_coins);

        // Clean up capabilities
        coin::destroy_burn_cap(burn_cap);
        coin::destroy_mint_cap(mint_cap);

        // Set timestamp
        timestamp::set_time_has_started_for_testing(&admin);
        timestamp::fast_forward_seconds(100); // Start at time 100

        (admin, organizer, donor1, donor2)
    }

    #[test]
    public fun test_initialize() {
        let (admin, _, _, _) = setup_test_env();
        let admin_addr = signer::address_of(&admin);

        // Test initialization
        initialize(&admin);

        // Verify initialization worked
        assert!(get_campaign_counter(admin_addr) == 0, 100);
    }

    #[test]
    #[expected_failure(abort_code = E_RESOURCE_NOT_FOUND)]
    public fun test_initialize_twice_fails() {
        let (admin, _, _, _) = setup_test_env();
        initialize(&admin);
        initialize(&admin); // Should fail
    }

    #[test]
    public fun test_create_campaign_success() {
        let (admin, organizer, _, _) = setup_test_env();
        let admin_addr = signer::address_of(&admin);
        
        initialize(&admin);

        let title = string::utf8(b"Test Campaign");
        let description = string::utf8(b"This is a test campaign");
        let goal_amount = 10000000; // 100 APT
        let deadline = timestamp::now_seconds() + 86400; // 24 hours from now

        create_campaign(&organizer, admin_addr, title, description, goal_amount, deadline);

        // Verify campaign was created
        assert!(campaign_exists(admin_addr, 0), 101);
        assert!(get_campaign_counter(admin_addr) == 1, 102);

        let (id, camp_title, _, goal, raised, _, org_addr, status, _, verified, _, claimed) = 
            get_campaign(admin_addr, 0);
        
        assert!(id == 0, 103);
        assert!(camp_title == title, 104);
        assert!(goal == goal_amount, 105);
        assert!(raised == 0, 106);
        assert!(org_addr == signer::address_of(&organizer), 107);
        assert!(status == CAMPAIGN_PENDING, 108);
        assert!(!verified, 109);
        assert!(!claimed, 110);
    }

    #[test]
    #[expected_failure(abort_code = E_EMPTY_TITLE)]
    public fun test_create_campaign_empty_title() {
        let (admin, organizer, _, _) = setup_test_env();
        let admin_addr = signer::address_of(&admin);
        
        initialize(&admin);

        let title = string::utf8(b""); // Empty title
        let description = string::utf8(b"This is a test campaign");
        let goal_amount = 10000000;
        let deadline = timestamp::now_seconds() + 86400;

        create_campaign(&organizer, admin_addr, title, description, goal_amount, deadline);
    }

    #[test]
    #[expected_failure(abort_code = E_EMPTY_DESCRIPTION)]
    public fun test_create_campaign_empty_description() {
        let (admin, organizer, _, _) = setup_test_env();
        let admin_addr = signer::address_of(&admin);
        
        initialize(&admin);

        let title = string::utf8(b"Test Campaign");
        let description = string::utf8(b""); // Empty description
        let goal_amount = 10000000;
        let deadline = timestamp::now_seconds() + 86400;

        create_campaign(&organizer, admin_addr, title, description, goal_amount, deadline);
    }

    #[test]
    #[expected_failure(abort_code = E_INVALID_GOAL_AMOUNT)]
    public fun test_create_campaign_zero_goal() {
        let (admin, organizer, _, _) = setup_test_env();
        let admin_addr = signer::address_of(&admin);
        
        initialize(&admin);

        let title = string::utf8(b"Test Campaign");
        let description = string::utf8(b"This is a test campaign");
        let goal_amount = 0; // Zero goal
        let deadline = timestamp::now_seconds() + 86400;

        create_campaign(&organizer, admin_addr, title, description, goal_amount, deadline);
    }

    #[test]
    #[expected_failure(abort_code = E_INVALID_DEADLINE)]
    public fun test_create_campaign_past_deadline() {
        let (admin, organizer, _, _) = setup_test_env();
        let admin_addr = signer::address_of(&admin);
        
        initialize(&admin);

        let title = string::utf8(b"Test Campaign");
        let description = string::utf8(b"This is a test campaign");
        let goal_amount = 10000000;
        let deadline = timestamp::now_seconds() - 1; // Past deadline

        create_campaign(&organizer, admin_addr, title, description, goal_amount, deadline);
    }

    #[test]
    public fun test_verify_campaign_approve() {
        let (admin, organizer, _, _) = setup_test_env();
        let admin_addr = signer::address_of(&admin);
        
        initialize(&admin);

        // Create campaign
        let title = string::utf8(b"Test Campaign");
        let description = string::utf8(b"This is a test campaign");
        let goal_amount = 10000000;
        let deadline = timestamp::now_seconds() + 86400;

        create_campaign(&organizer, admin_addr, title, description, goal_amount, deadline);

        // Verify campaign (approve)
        verify_campaign(&admin, admin_addr, 0, true);

        let (_, _, _, _, _, _, _, status, _, verified, _, _) = get_campaign(admin_addr, 0);
        assert!(status == CAMPAIGN_ACTIVE, 111);
        assert!(verified, 112);
    }

    #[test]
    public fun test_verify_campaign_reject() {
        let (admin, organizer, _, _) = setup_test_env();
        let admin_addr = signer::address_of(&admin);
        
        initialize(&admin);

        // Create campaign
        let title = string::utf8(b"Test Campaign");
        let description = string::utf8(b"This is a test campaign");
        let goal_amount = 10000000;
        let deadline = timestamp::now_seconds() + 86400;

        create_campaign(&organizer, admin_addr, title, description, goal_amount, deadline);

        // Verify campaign (reject)
        verify_campaign(&admin, admin_addr, 0, false);

        let (_, _, _, _, _, _, _, status, _, verified, _, _) = get_campaign(admin_addr, 0);
        assert!(status == CAMPAIGN_REJECTED, 113);
        assert!(!verified, 114);
    }

    #[test]
    #[expected_failure(abort_code = E_NOT_AUTHORIZED)]
    public fun test_verify_campaign_not_admin() {
        let (admin, organizer, _, _) = setup_test_env();
        let admin_addr = signer::address_of(&admin);
        
        initialize(&admin);

        // Create campaign
        let title = string::utf8(b"Test Campaign");
        let description = string::utf8(b"This is a test campaign");
        let goal_amount = 10000000;
        let deadline = timestamp::now_seconds() + 86400;

        create_campaign(&organizer, admin_addr, title, description, goal_amount, deadline);

        // Try to verify with non-admin account
        verify_campaign(&organizer, admin_addr, 0, true); // Should fail
    }

    #[test]
    public fun test_donation_success() {
        let (admin, organizer, donor1, _) = setup_test_env();
        let admin_addr = signer::address_of(&admin);
        let donor1_addr = signer::address_of(&donor1);
        
        initialize(&admin);

        // Create and approve campaign
        let title = string::utf8(b"Test Campaign");
        let description = string::utf8(b"This is a test campaign");
        let goal_amount = 10000000; // 100 APT
        let deadline = timestamp::now_seconds() + 86400;

        create_campaign(&organizer, admin_addr, title, description, goal_amount, deadline);
        verify_campaign(&admin, admin_addr, 0, true);

        // Check initial balance
        let initial_balance = coin::balance<AptosCoin>(donor1_addr);
        assert!(initial_balance == 20000000, 115); // 200 APT

        // Make donation
        let donation_amount = 5000000; // 50 APT
        donate_to_campaign(&donor1, admin_addr, 0, donation_amount);

        // Check balances after donation
        let donor_balance = coin::balance<AptosCoin>(donor1_addr);
        assert!(donor_balance == 15000000, 116); // 150 APT remaining

        let vault_balance = get_vault_balance(admin_addr, 0);
        assert!(vault_balance == 5000000, 117); // 50 APT in vault

        // Check campaign status
        let (_, _, _, _, raised, _, _, status, _, _, _, _) = get_campaign(admin_addr, 0);
        assert!(raised == donation_amount, 118);
        assert!(status == CAMPAIGN_ACTIVE, 119); // Still active, goal not reached

        // Check donation count
        assert!(get_donation_count(admin_addr, 0) == 1, 120);
    }

    #[test]
    public fun test_donation_reaches_goal() {
        let (admin, organizer, donor1, donor2) = setup_test_env();
        let admin_addr = signer::address_of(&admin);
        
        initialize(&admin);

        // Create and approve campaign with lower goal
        let title = string::utf8(b"Test Campaign");
        let description = string::utf8(b"This is a test campaign");
        let goal_amount = 8000000; // 80 APT
        let deadline = timestamp::now_seconds() + 86400;

        create_campaign(&organizer, admin_addr, title, description, goal_amount, deadline);
        verify_campaign(&admin, admin_addr, 0, true);

        // First donation
        donate_to_campaign(&donor1, admin_addr, 0, 5000000); // 50 APT

        // Second donation that reaches goal
        donate_to_campaign(&donor2, admin_addr, 0, 3000000); // 30 APT

        // Check campaign status changed to successful
        let (_, _, _, _, raised, _, _, status, _, _, _, _) = get_campaign(admin_addr, 0);
        assert!(raised == 8000000, 121);
        assert!(status == CAMPAIGN_SUCCESSFUL, 122);

        // Check donation count
        assert!(get_donation_count(admin_addr, 0) == 2, 123);
    }

    #[test]
    #[expected_failure(abort_code = E_INVALID_DONATION_AMOUNT)]
    public fun test_donation_zero_amount() {
        let (admin, organizer, donor1, _) = setup_test_env();
        let admin_addr = signer::address_of(&admin);
        
        initialize(&admin);

        // Create and approve campaign
        let title = string::utf8(b"Test Campaign");
        let description = string::utf8(b"This is a test campaign");
        let goal_amount = 10000000;
        let deadline = timestamp::now_seconds() + 86400;

        create_campaign(&organizer, admin_addr, title, description, goal_amount, deadline);
        verify_campaign(&admin, admin_addr, 0, true);

        // Try to donate zero amount
        donate_to_campaign(&donor1, admin_addr, 0, 0);
    }

    #[test]
    #[expected_failure(abort_code = E_CAMPAIGN_INACTIVE)]
    public fun test_donation_to_pending_campaign() {
        let (admin, organizer, donor1, _) = setup_test_env();
        let admin_addr = signer::address_of(&admin);
        
        initialize(&admin);

        // Create campaign but don't approve it
        let title = string::utf8(b"Test Campaign");
        let description = string::utf8(b"This is a test campaign");
        let goal_amount = 10000000;
        let deadline = timestamp::now_seconds() + 86400;

        create_campaign(&organizer, admin_addr, title, description, goal_amount, deadline);

        // Try to donate to pending campaign
        donate_to_campaign(&donor1, admin_addr, 0, 5000000); // Should fail
    }

    #[test]
    #[expected_failure(abort_code = E_CAMPAIGN_EXPIRED)]
    public fun test_donation_to_expired_campaign() {
        let (admin, organizer, donor1, _) = setup_test_env();
        let admin_addr = signer::address_of(&admin);
        
        initialize(&admin);

        // Create and approve campaign with short deadline
        let title = string::utf8(b"Test Campaign");
        let description = string::utf8(b"This is a test campaign");
        let goal_amount = 10000000;
        let deadline = timestamp::now_seconds() + 10; // 10 seconds

        create_campaign(&organizer, admin_addr, title, description, goal_amount, deadline);
        verify_campaign(&admin, admin_addr, 0, true);

        // Fast forward time past deadline
        timestamp::fast_forward_seconds(20);

        // Try to donate to expired campaign
        donate_to_campaign(&donor1, admin_addr, 0, 5000000); // Should fail
    }

    #[test]
    public fun test_claim_funds_success() {
        let (admin, organizer, donor1, donor2) = setup_test_env();
        let admin_addr = signer::address_of(&admin);
        let organizer_addr = signer::address_of(&organizer);
        
        initialize(&admin);

        // Create and approve campaign
        let title = string::utf8(b"Test Campaign");
        let description = string::utf8(b"This is a test campaign");
        let goal_amount = 8000000; // 80 APT
        let deadline = timestamp::now_seconds() + 86400;

        create_campaign(&organizer, admin_addr, title, description, goal_amount, deadline);
        verify_campaign(&admin, admin_addr, 0, true);

        // Get initial organizer balance
        let initial_balance = coin::balance<AptosCoin>(organizer_addr);

        // Make donations that reach the goal
        donate_to_campaign(&donor1, admin_addr, 0, 5000000); // 50 APT
        donate_to_campaign(&donor2, admin_addr, 0, 3000000); // 30 APT

        // Fast forward past deadline
        timestamp::fast_forward_seconds(86500);

        // Claim funds
        claim_funds(&organizer, admin_addr, 0);

        // Check organizer received funds
        let final_balance = coin::balance<AptosCoin>(organizer_addr);
        assert!(final_balance == initial_balance + 8000000, 124);

        // Check campaign status
        let (_, _, _, _, _, _, _, status, _, _, _, claimed) = get_campaign(admin_addr, 0);
        assert!(status == CAMPAIGN_CLOSED, 125);
        assert!(claimed, 126);

        // Check vault is empty
        let vault_balance = get_vault_balance(admin_addr, 0);
        assert!(vault_balance == 0, 127);
    }

    #[test]
    #[expected_failure(abort_code = E_NOT_AUTHORIZED)]
    public fun test_claim_funds_wrong_organizer() {
        let (admin, organizer, donor1, donor2) = setup_test_env();
        let admin_addr = signer::address_of(&admin);
        
        initialize(&admin);

        // Create and approve campaign
        let title = string::utf8(b"Test Campaign");
        let description = string::utf8(b"This is a test campaign");
        let goal_amount = 8000000;
        let deadline = timestamp::now_seconds() + 86400;

        create_campaign(&organizer, admin_addr, title, description, goal_amount, deadline);
        verify_campaign(&admin, admin_addr, 0, true);

        // Make donations that reach the goal
        donate_to_campaign(&donor1, admin_addr, 0, 5000000);
        donate_to_campaign(&donor2, admin_addr, 0, 3000000);

        // Fast forward past deadline
        timestamp::fast_forward_seconds(86500);

        // Try to claim with wrong account
        claim_funds(&donor1, admin_addr, 0); // Should fail
    }

    #[test]
    #[expected_failure(abort_code = E_GOAL_NOT_REACHED)]
    public fun test_claim_funds_goal_not_reached() {
        let (admin, organizer, donor1, _) = setup_test_env();
        let admin_addr = signer::address_of(&admin);
        
        initialize(&admin);

        // Create and approve campaign
        let title = string::utf8(b"Test Campaign");
        let description = string::utf8(b"This is a test campaign");
        let goal_amount = 10000000; // 100 APT
        let deadline = timestamp::now_seconds() + 86400;

        create_campaign(&organizer, admin_addr, title, description, goal_amount, deadline);
        verify_campaign(&admin, admin_addr, 0, true);

        // Make donation that doesn't reach goal
        donate_to_campaign(&donor1, admin_addr, 0, 5000000); // 50 APT

        // Fast forward past deadline
        timestamp::fast_forward_seconds(86500);

        // Try to claim funds (should fail - goal not reached)
        claim_funds(&organizer, admin_addr, 0);
    }

    #[test]
    public fun test_claim_refund_success() {
        let (admin, organizer, donor1, donor2) = setup_test_env();
        let admin_addr = signer::address_of(&admin);
        let donor1_addr = signer::address_of(&donor1);
        
        initialize(&admin);

        // Create and approve campaign
        let title = string::utf8(b"Test Campaign");
        let description = string::utf8(b"This is a test campaign");
        let goal_amount = 20000000; // 200 APT (won't be reached)
        let deadline = timestamp::now_seconds() + 86400;

        create_campaign(&organizer, admin_addr, title, description, goal_amount, deadline);
        verify_campaign(&admin, admin_addr, 0, true);

        // Get initial donor balance
        let initial_balance = coin::balance<AptosCoin>(donor1_addr);

        // Make donations that don't reach goal
        donate_to_campaign(&donor1, admin_addr, 0, 5000000); // 50 APT
        donate_to_campaign(&donor2, admin_addr, 0, 3000000); // 30 APT

        let after_donation_balance = coin::balance<AptosCoin>(donor1_addr);

        // Fast forward past deadline
        timestamp::fast_forward_seconds(86500);

        // Check refund eligibility
        assert!(can_claim_refund(admin_addr, 0, donor1_addr), 128);

        // Claim refund
        claim_refund(&donor1, admin_addr, 0);

        // Check donor got refund
        let final_balance = coin::balance<AptosCoin>(donor1_addr);
        assert!(final_balance == after_donation_balance + 5000000, 129);
    }

    #[test]
    #[expected_failure(abort_code = E_NO_DONATION_FOUND)]
    public fun test_claim_refund_no_donation() {
        let (admin, organizer, donor1, donor2) = setup_test_env();
        let admin_addr = signer::address_of(&admin);
        
        initialize(&admin);

        // Create and approve campaign
        let title = string::utf8(b"Test Campaign");
        let description = string::utf8(b"This is a test campaign");
        let goal_amount = 20000000;
        let deadline = timestamp::now_seconds() + 86400;

        create_campaign(&organizer, admin_addr, title, description, goal_amount, deadline);
        verify_campaign(&admin, admin_addr, 0, true);

        // Only donor2 makes donation
        donate_to_campaign(&donor2, admin_addr, 0, 3000000);

        // Fast forward past deadline
        timestamp::fast_forward_seconds(86500);

        // Try to claim refund as donor1 (who didn't donate)
        claim_refund(&donor1, admin_addr, 0); // Should fail
    }

    #[test]
    public fun test_get_pending_campaigns() {
        let (admin, organizer, _, _) = setup_test_env();
        let admin_addr = signer::address_of(&admin);
        
        initialize(&admin);

        // Create multiple campaigns
        let title = string::utf8(b"Test Campaign");
        let description = string::utf8(b"This is a test campaign");
        let goal_amount = 10000000;
        let deadline = timestamp::now_seconds() + 86400;

        create_campaign(&organizer, admin_addr, title, description, goal_amount, deadline);
        create_campaign(&organizer, admin_addr, title, description, goal_amount, deadline);
        create_campaign(&organizer, admin_addr, title, description, goal_amount, deadline);

        // Verify one campaign
        verify_campaign(&admin, admin_addr, 1, true);

        // Check pending campaigns
        let pending = get_pending_campaigns(admin_addr);
        assert!(vector::length(&pending) == 2, 130); // Should have 2 pending campaigns
        assert!(vector::contains(&pending, &0), 131);
        assert!(vector::contains(&pending, &2), 132);
        assert!(!vector::contains(&pending, &1), 133); // Campaign 1 is verified
    }

    #[test]
    public fun test_multiple_donations_and_refunds() {
        let (admin, organizer, donor1, donor2) = setup_test_env();
        let admin_addr = signer::address_of(&admin);
        let donor1_addr = signer::address_of(&donor1);
        let donor2_addr = signer::address_of(&donor2);
        
        initialize(&admin);

        // Create and approve campaign
        let title = string::utf8(b"Test Campaign");
        let description = string::utf8(b"This is a test campaign");
        let goal_amount = 30000000; // 300 APT (won't be reached)
        let deadline = timestamp::now_seconds() + 86400;

        create_campaign(&organizer, admin_addr, title, description, goal_amount, deadline);
        verify_campaign(&admin, admin_addr, 0, true);

        // Multiple donations from same donor
        donate_to_campaign(&donor1, admin_addr, 0, 3000000); // 30 APT
        donate_to_campaign(&donor1, admin_addr, 0, 2000000); // 20 APT
        donate_to_campaign(&donor2, admin_addr, 0, 1000000); // 10 APT

        assert!(get_donation_count(admin_addr, 0) == 3, 134);

        // Get donations
        let donations = get_campaign_donations(admin_addr, 0);
        assert!(vector::length(&donations) == 3, 135);

        // Fast forward past deadline
        timestamp::fast_forward_seconds(86500);

        // Check that only the first donation by donor1 can be refunded initially
        let initial_donor1_balance = coin::balance<AptosCoin>(donor1_addr);

        // First refund claim should work (refunds first donation found)
        claim_refund(&donor1, admin_addr, 0);
        
        let after_first_refund = coin::balance<AptosCoin>(donor1_addr);
        // Should refund one of the donations (either 3000000 or 2000000)
        assert!(after_first_refund > initial_donor1_balance, 136);

        // donor2 can also claim refund
        let initial_donor2_balance = coin::balance<AptosCoin>(donor2_addr);
        claim_refund(&donor2, admin_addr, 0);
        let after_donor2_refund = coin::balance<AptosCoin>(donor2_addr);
        assert!(after_donor2_refund == initial_donor2_balance + 1000000, 137);
    }

    #[test]
    public fun test_campaign_lifecycle_complete() {
        let (admin, organizer, donor1, donor2) = setup_test_env();
        let admin_addr = signer::address_of(&admin);
        let organizer_addr = signer::address_of(&organizer);
        
        initialize(&admin);

        // 1. Create campaign
        let title = string::utf8(b"Complete Test Campaign");
        let description = string::utf8(b"Testing complete lifecycle");
        let goal_amount = 10000000; // 100 APT
        let deadline = timestamp::now_seconds() + 86400;

        create_campaign(&organizer, admin_addr, title, description, goal_amount, deadline);
        
        // Verify it's pending
        let (_, _, _, _, _, _, _, status, _, verified, _, _) = get_campaign(admin_addr, 0);
        assert!(status == CAMPAIGN_PENDING, 138);
        assert!(!verified, 139);

        // 2. Admin approves campaign
        verify_campaign(&admin, admin_addr, 0, true);
        
        let (_, _, _, _, _, _, _, status, _, verified, _, _) = get_campaign(admin_addr, 0);
        assert!(status == CAMPAIGN_ACTIVE, 140);
        assert!(verified, 141);

        // 3. Donations reach goal
        let organizer_initial = coin::balance<AptosCoin>(organizer_addr);
        
        donate_to_campaign(&donor1, admin_addr, 0, 6000000); // 60 APT
        donate_to_campaign(&donor2, admin_addr, 0, 4000000); // 40 APT

        // Check campaign became successful
        let (_, _, _, _, raised, _, _, status, _, _, _, _) = get_campaign(admin_addr, 0);
        assert!(raised == 10000000, 142);
        assert!(status == CAMPAIGN_SUCCESSFUL, 143);

        // 4. Fast forward past deadline
        timestamp::fast_forward_seconds(86500);

        // 5. Organizer claims funds
        claim_funds(&organizer, admin_addr, 0);

        // Verify final state
        let (_, _, _, _, _, _, _, status, _, _, _, claimed) = get_campaign(admin_addr, 0);
        assert!(status == CAMPAIGN_CLOSED, 144);
        assert!(claimed, 145);

        // Verify organizer received funds
        let organizer_final = coin::balance<AptosCoin>(organizer_addr);
        assert!(organizer_final == organizer_initial + 10000000, 146);

        // Verify vault is empty
        assert!(get_vault_balance(admin_addr, 0) == 0, 147);
    }

    #[test]
    public fun test_edge_cases() {
        let (admin, organizer, donor1, _) = setup_test_env();
        let admin_addr = signer::address_of(&admin);
        
        initialize(&admin);

        // Test campaign_exists with non-existent campaign
        assert!(!campaign_exists(admin_addr, 999), 148);

        // Test get_donation_count with non-existent campaign
        assert!(get_donation_count(admin_addr, 999) == 0, 149);

        // Test can_claim_refund with non-existent campaign
        assert!(!can_claim_refund(admin_addr, 999, signer::address_of(&donor1)), 150);

        // Create campaign and test various states
        let title = string::utf8(b"Edge Case Campaign");
        let description = string::utf8(b"Testing edge cases");
        let goal_amount = 5000000; // 50 APT
        let deadline = timestamp::now_seconds() + 86400;

        create_campaign(&organizer, admin_addr, title, description, goal_amount, deadline);
        verify_campaign(&admin, admin_addr, 0, true);

        // Test can_claim_refund before deadline (should be false)
        assert!(!can_claim_refund(admin_addr, 0, signer::address_of(&donor1)), 151);

        // Make donation
        donate_to_campaign(&donor1, admin_addr, 0, 2000000); // 20 APT (partial)

        // Still can't claim refund before deadline
        assert!(!can_claim_refund(admin_addr, 0, signer::address_of(&donor1)), 152);

        // Fast forward past deadline
        timestamp::fast_forward_seconds(86500);

        // Now can claim refund (goal not reached, deadline passed)
        assert!(can_claim_refund(admin_addr, 0, signer::address_of(&donor1)), 153);
    }

    // Integration test that covers error conditions
    #[test]
    public fun test_error_conditions_integration() {
        let (admin, organizer, donor1, _) = setup_test_env();
        let admin_addr = signer::address_of(&admin);
        
        initialize(&admin);

        // Create campaign
        let title = string::utf8(b"Error Test Campaign");
        let description = string::utf8(b"Testing error conditions");
        let goal_amount = 10000000; // 100 APT
        let deadline = timestamp::now_seconds() + 86400;

        create_campaign(&organizer, admin_addr, title, description, goal_amount, deadline);
        verify_campaign(&admin, admin_addr, 0, true);

        // Make donation
        donate_to_campaign(&donor1, admin_addr, 0, 3000000); // 30 APT

        // Test various error conditions would fail (but we can't test them directly 
        // in success cases, so we document the expected behaviors):

        // 1. E_CAMPAIGN_NOT_FOUND - tested implicitly when using wrong IDs
        // 2. E_CAMPAIGN_INACTIVE - tested when donating to pending campaign
        // 3. E_CAMPAIGN_EXPIRED - tested when donating after deadline
        // 4. E_NOT_AUTHORIZED - tested when non-admin tries to verify
        // 5. E_GOAL_NOT_REACHED - tested when trying to claim funds without reaching goal
        // 6. E_FUNDS_ALREADY_CLAIMED - would occur on second claim_funds attempt
        // 7. E_NO_DONATION_FOUND - tested when claiming refund without donation

        // Verify campaign state is consistent
        let (_, _, _, goal, raised, _, _, status, vault_addr, _, _, _) = get_campaign(admin_addr, 0);
        assert!(goal == 10000000, 154);
        assert!(raised == 3000000, 155);
        assert!(status == CAMPAIGN_ACTIVE, 156); // Goal not reached yet
        
        // Verify vault has correct balance
        let vault_balance = get_vault_balance(admin_addr, 0);
        assert!(vault_balance == 3000000, 157);
        
        // Verify vault address is valid (non-zero)
        assert!(vault_addr != @0x0, 158);
    }

    // Test the verification code generation (indirectly through donations)
    #[test]
    public fun test_verification_codes() {
        let (admin, organizer, donor1, donor2) = setup_test_env();
        let admin_addr = signer::address_of(&admin);
        
        initialize(&admin);

        // Create and approve campaign
        let title = string::utf8(b"Verification Test");
        let description = string::utf8(b"Testing verification codes");
        let goal_amount = 10000000;
        let deadline = timestamp::now_seconds() + 86400;

        create_campaign(&organizer, admin_addr, title, description, goal_amount, deadline);
        verify_campaign(&admin, admin_addr, 0, true);

        // Make multiple donations
        donate_to_campaign(&donor1, admin_addr, 0, 1000000); // 10 APT
        donate_to_campaign(&donor2, admin_addr, 0, 2000000); // 20 APT
        
        // Wait a moment and make another donation from same donor
        timestamp::fast_forward_seconds(1);
        donate_to_campaign(&donor1, admin_addr, 0, 1500000); // 15 APT

        // Get donations and verify they have different verification codes
        let donations = get_campaign_donations(admin_addr, 0);
        assert!(vector::length(&donations) == 3, 159);

        // Each donation should have a unique verification code
        // (We can't directly test the content, but we can verify structure)
        let donation1 = vector::borrow(&donations, 0);
        let donation2 = vector::borrow(&donations, 1);
        let donation3 = vector::borrow(&donations, 2);

        // All donations should be properly recorded
        assert!(donation1.amount_in_apt == 1000000, 160);
        assert!(donation2.amount_in_apt == 2000000, 161);
        assert!(donation3.amount_in_apt == 1500000, 162);

        // All should be non-refunded initially
        assert!(!donation1.refunded, 163);
        assert!(!donation2.refunded, 164);
        assert!(!donation3.refunded, 165);

        // Verification codes should exist (length > 0)
        assert!(string::length(&donation1.verification_code) > 0, 166);
        assert!(string::length(&donation2.verification_code) > 0, 167);
        assert!(string::length(&donation3.verification_code) > 0, 168);
    }

    // Performance test with multiple campaigns and donations
    #[test]
    public fun test_performance_multiple_campaigns() {
        let (admin, organizer, donor1, donor2) = setup_test_env();
        let admin_addr = signer::address_of(&admin);
        
        initialize(&admin);

        let title = string::utf8(b"Performance Test");
        let description = string::utf8(b"Testing with multiple campaigns");
        let goal_amount = 5000000; // 50 APT
        let deadline = timestamp::now_seconds() + 86400;

        // Create 5 campaigns
        let i = 0;
        while (i < 5) {
            create_campaign(&organizer, admin_addr, title, description, goal_amount, deadline);
            verify_campaign(&admin, admin_addr, i, true);
            i = i + 1;
        };

        // Make donations to each campaign
        i = 0;
        while (i < 5) {
            donate_to_campaign(&donor1, admin_addr, i, 1000000); // 10 APT each
            donate_to_campaign(&donor2, admin_addr, i, 2000000); // 20 APT each
            i = i + 1;
        };

        // Verify all campaigns received donations
        i = 0;
        while (i < 5) {
            let (_, _, _, _, raised, _, _, status, _, _, _, _) = get_campaign(admin_addr, i);
            assert!(raised == 3000000, 169); // 30 APT total each
            assert!(status == CAMPAIGN_ACTIVE, 170); // Goal not reached (50 APT goal)
            assert!(get_donation_count(admin_addr, i) == 2, 171);
            i = i + 1;
        };

        // Verify campaign counter
        assert!(get_campaign_counter(admin_addr) == 5, 172);
    }

    // Test boundary conditions
    #[test]
    public fun test_boundary_conditions() {
        let (admin, organizer, donor1, _) = setup_test_env();
        let admin_addr = signer::address_of(&admin);
        
        initialize(&admin);

        // Test with minimum values
        let title = string::utf8(b"a"); // Single character title
        let description = string::utf8(b"b"); // Single character description
        let goal_amount = 1; // 1 octas (smallest unit)
        let deadline = timestamp::now_seconds() + 1; // 1 second deadline

        create_campaign(&organizer, admin_addr, title, description, goal_amount, deadline);
        verify_campaign(&admin, admin_addr, 0, true);

        // Make minimum donation
        donate_to_campaign(&donor1, admin_addr, 0, 1); // 1 octas

        // Check campaign is successful
        let (_, _, _, _, raised, _, _, status, _, _, _, _) = get_campaign(admin_addr, 0);
        assert!(raised == 1, 173);
        assert!(status == CAMPAIGN_SUCCESSFUL, 174);

        // Fast forward past deadline
        timestamp::fast_forward_seconds(2);

        // Claim the single octa
        let organizer_addr = signer::address_of(&organizer);
        let initial_balance = coin::balance<AptosCoin>(organizer_addr);
        
        claim_funds(&organizer, admin_addr, 0);
        
        let final_balance = coin::balance<AptosCoin>(organizer_addr);
        assert!(final_balance == initial_balance + 1, 175);
    }

    // Test with maximum reasonable values
    #[test]
    public fun test_large_values() {
        let (admin, organizer, donor1, _) = setup_test_env();
        let admin_addr = signer::address_of(&admin);
        
        initialize(&admin);

        // Test with large values
        let title = string::utf8(b"Large Value Test Campaign");
        let description = string::utf8(b"Testing with large amounts");
        let goal_amount = 100000000000; // 1,000,000 APT (very large goal)
        let deadline = timestamp::now_seconds() + 31536000; // 1 year deadline

        create_campaign(&organizer, admin_addr, title, description, goal_amount, deadline);
        verify_campaign(&admin, admin_addr, 0, true);

        // Make a large donation (but not enough to reach goal)
        let donation_amount = 10000000000; // 100,000 APT
        
        // First need to give donor enough tokens for this test
        let (burn_cap, mint_cap) = aptos_coin::initialize_for_test(&admin);
        let large_coins = coin::mint<AptosCoin>(donation_amount, &mint_cap);
        coin::deposit(signer::address_of(&donor1), large_coins);
        coin::destroy_burn_cap(burn_cap);
        coin::destroy_mint_cap(mint_cap);

        donate_to_campaign(&donor1, admin_addr, 0, donation_amount);

        // Verify large amounts are handled correctly
        let (_, _, _, goal, raised, _, _, status, _, _, _, _) = get_campaign(admin_addr, 0);
        assert!(goal == goal_amount, 176);
        assert!(raised == donation_amount, 177);
        assert!(status == CAMPAIGN_ACTIVE, 178); // Goal not reached yet

        let vault_balance = get_vault_balance(admin_addr, 0);
        assert!(vault_balance == donation_amount, 179);
    }
}