import sys
from google.ads.googleads.client import GoogleAdsClient

# Guard added 2026-12-24, as in the other Google Ads scripts: the account was restructured on 2026-11-06
# (~/ASC/CHANGES-2026-11-06.md). This one removes three campaigns with no further question.
if "--i-read-changes-2026-11-06" not in sys.argv:
    sys.exit("Refusing to run: read ~/ASC/CHANGES-2026-11-06.md first (the account was restructured on 2026-11-06), "
             "then rerun with --i-read-changes-2026-11-06.")

CUSTOMER_ID = "4509379845"
CAMPAIGNS_TO_DELETE = [
    "23961013815", # V4
    "23961026577", # V6
    "23966076443"  # V5
]

def main(client, customer_id):
    campaign_service = client.get_service("CampaignService")
    
    operations = []
    for camp_id in CAMPAIGNS_TO_DELETE:
        operation = client.get_type("CampaignOperation")
        operation.remove = campaign_service.campaign_path(customer_id, camp_id)
        operations.append(operation)
        
    print(f"Deleting {len(operations)} campaigns...")
    response = campaign_service.mutate_campaigns(customer_id=customer_id, operations=operations)
    
    for result in response.results:
        print(f"Successfully Removed Campaign: {result.resource_name}")

if __name__ == "__main__":
    try:
        googleads_client = GoogleAdsClient.load_from_storage("google_ads_automation_payload/google-ads.yaml")
        main(googleads_client, CUSTOMER_ID)
    except Exception as e:
        print(f"Error: {e}")
