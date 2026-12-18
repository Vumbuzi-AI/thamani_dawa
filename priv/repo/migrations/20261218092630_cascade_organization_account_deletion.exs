defmodule ThamaniDawa.Repo.Migrations.CascadeOrganizationAccountDeletion do
  use Ecto.Migration

  # NO ACTION still rejects dangling references, but checks after the whole
  # cascading DELETE so historical rows owned by the same tenant can go together.
  def change do
    execute(
      "ALTER TABLE audit_logs DROP CONSTRAINT audit_logs_organization_id_fkey, ADD CONSTRAINT audit_logs_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES organizations(id) ON DELETE CASCADE",
      "ALTER TABLE audit_logs DROP CONSTRAINT audit_logs_organization_id_fkey, ADD CONSTRAINT audit_logs_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES organizations(id) ON DELETE SET NULL"
    )

    execute(
      "ALTER TABLE crm_contacts DROP CONSTRAINT crm_contacts_organization_id_fkey, ADD CONSTRAINT crm_contacts_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES organizations(id) ON DELETE CASCADE",
      "ALTER TABLE crm_contacts DROP CONSTRAINT crm_contacts_organization_id_fkey, ADD CONSTRAINT crm_contacts_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES organizations(id) ON DELETE SET NULL"
    )

    execute(
      "ALTER TABLE customer_return_items DROP CONSTRAINT customer_return_items_organization_id_fkey, ADD CONSTRAINT customer_return_items_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES organizations(id) ON DELETE CASCADE",
      "ALTER TABLE customer_return_items DROP CONSTRAINT customer_return_items_organization_id_fkey, ADD CONSTRAINT customer_return_items_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES organizations(id) ON DELETE RESTRICT"
    )

    execute(
      "ALTER TABLE customer_return_items DROP CONSTRAINT customer_return_items_product_id_fkey, ADD CONSTRAINT customer_return_items_product_id_fkey FOREIGN KEY (product_id) REFERENCES products(id) ON DELETE NO ACTION",
      "ALTER TABLE customer_return_items DROP CONSTRAINT customer_return_items_product_id_fkey, ADD CONSTRAINT customer_return_items_product_id_fkey FOREIGN KEY (product_id) REFERENCES products(id) ON DELETE RESTRICT"
    )

    execute(
      "ALTER TABLE customer_returns DROP CONSTRAINT customer_returns_customer_id_fkey, ADD CONSTRAINT customer_returns_customer_id_fkey FOREIGN KEY (customer_id) REFERENCES customers(id) ON DELETE NO ACTION",
      "ALTER TABLE customer_returns DROP CONSTRAINT customer_returns_customer_id_fkey, ADD CONSTRAINT customer_returns_customer_id_fkey FOREIGN KEY (customer_id) REFERENCES customers(id) ON DELETE RESTRICT"
    )

    execute(
      "ALTER TABLE customer_returns DROP CONSTRAINT customer_returns_organization_id_fkey, ADD CONSTRAINT customer_returns_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES organizations(id) ON DELETE CASCADE",
      "ALTER TABLE customer_returns DROP CONSTRAINT customer_returns_organization_id_fkey, ADD CONSTRAINT customer_returns_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES organizations(id) ON DELETE RESTRICT"
    )

    execute(
      "ALTER TABLE customer_returns DROP CONSTRAINT customer_returns_site_id_fkey, ADD CONSTRAINT customer_returns_site_id_fkey FOREIGN KEY (site_id) REFERENCES sites(id) ON DELETE NO ACTION",
      "ALTER TABLE customer_returns DROP CONSTRAINT customer_returns_site_id_fkey, ADD CONSTRAINT customer_returns_site_id_fkey FOREIGN KEY (site_id) REFERENCES sites(id) ON DELETE RESTRICT"
    )

    execute(
      "ALTER TABLE customers DROP CONSTRAINT customers_organization_id_fkey, ADD CONSTRAINT customers_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES organizations(id) ON DELETE CASCADE",
      "ALTER TABLE customers DROP CONSTRAINT customers_organization_id_fkey, ADD CONSTRAINT customers_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES organizations(id) ON DELETE RESTRICT"
    )

    execute(
      "ALTER TABLE customers DROP CONSTRAINT customers_site_id_fkey, ADD CONSTRAINT customers_site_id_fkey FOREIGN KEY (site_id) REFERENCES sites(id) ON DELETE NO ACTION",
      "ALTER TABLE customers DROP CONSTRAINT customers_site_id_fkey, ADD CONSTRAINT customers_site_id_fkey FOREIGN KEY (site_id) REFERENCES sites(id) ON DELETE RESTRICT"
    )

    execute(
      "ALTER TABLE epcis_outbox_events DROP CONSTRAINT epcis_outbox_events_organization_id_fkey, ADD CONSTRAINT epcis_outbox_events_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES organizations(id) ON DELETE CASCADE",
      "ALTER TABLE epcis_outbox_events DROP CONSTRAINT epcis_outbox_events_organization_id_fkey, ADD CONSTRAINT epcis_outbox_events_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES organizations(id) ON DELETE RESTRICT"
    )

    execute(
      "ALTER TABLE goods_receipts DROP CONSTRAINT goods_receipts_received_by_id_fkey, ADD CONSTRAINT goods_receipts_received_by_id_fkey FOREIGN KEY (received_by_id) REFERENCES users(id) ON DELETE NO ACTION",
      "ALTER TABLE goods_receipts DROP CONSTRAINT goods_receipts_received_by_id_fkey, ADD CONSTRAINT goods_receipts_received_by_id_fkey FOREIGN KEY (received_by_id) REFERENCES users(id) ON DELETE RESTRICT"
    )

    execute(
      "ALTER TABLE goods_receipts DROP CONSTRAINT goods_receipts_received_by_mobile_user_id_fkey, ADD CONSTRAINT goods_receipts_received_by_mobile_user_id_fkey FOREIGN KEY (received_by_mobile_user_id) REFERENCES distributor_mobile_users(id) ON DELETE NO ACTION",
      "ALTER TABLE goods_receipts DROP CONSTRAINT goods_receipts_received_by_mobile_user_id_fkey, ADD CONSTRAINT goods_receipts_received_by_mobile_user_id_fkey FOREIGN KEY (received_by_mobile_user_id) REFERENCES distributor_mobile_users(id) ON DELETE RESTRICT"
    )

    execute(
      "ALTER TABLE inventory_disposal_items DROP CONSTRAINT inventory_disposal_items_batch_id_fkey, ADD CONSTRAINT inventory_disposal_items_batch_id_fkey FOREIGN KEY (batch_id) REFERENCES batches(id) ON DELETE NO ACTION",
      "ALTER TABLE inventory_disposal_items DROP CONSTRAINT inventory_disposal_items_batch_id_fkey, ADD CONSTRAINT inventory_disposal_items_batch_id_fkey FOREIGN KEY (batch_id) REFERENCES batches(id) ON DELETE RESTRICT"
    )

    execute(
      "ALTER TABLE inventory_disposal_items DROP CONSTRAINT inventory_disposal_items_organization_id_fkey, ADD CONSTRAINT inventory_disposal_items_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES organizations(id) ON DELETE CASCADE",
      "ALTER TABLE inventory_disposal_items DROP CONSTRAINT inventory_disposal_items_organization_id_fkey, ADD CONSTRAINT inventory_disposal_items_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES organizations(id) ON DELETE RESTRICT"
    )

    execute(
      "ALTER TABLE inventory_disposals DROP CONSTRAINT inventory_disposals_organization_id_fkey, ADD CONSTRAINT inventory_disposals_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES organizations(id) ON DELETE CASCADE",
      "ALTER TABLE inventory_disposals DROP CONSTRAINT inventory_disposals_organization_id_fkey, ADD CONSTRAINT inventory_disposals_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES organizations(id) ON DELETE RESTRICT"
    )

    execute(
      "ALTER TABLE inventory_disposals DROP CONSTRAINT inventory_disposals_site_id_fkey, ADD CONSTRAINT inventory_disposals_site_id_fkey FOREIGN KEY (site_id) REFERENCES sites(id) ON DELETE NO ACTION",
      "ALTER TABLE inventory_disposals DROP CONSTRAINT inventory_disposals_site_id_fkey, ADD CONSTRAINT inventory_disposals_site_id_fkey FOREIGN KEY (site_id) REFERENCES sites(id) ON DELETE RESTRICT"
    )

    execute(
      "ALTER TABLE lab_order_results DROP CONSTRAINT lab_order_results_lab_test_id_fkey, ADD CONSTRAINT lab_order_results_lab_test_id_fkey FOREIGN KEY (lab_test_id) REFERENCES lab_tests(id) ON DELETE NO ACTION",
      "ALTER TABLE lab_order_results DROP CONSTRAINT lab_order_results_lab_test_id_fkey, ADD CONSTRAINT lab_order_results_lab_test_id_fkey FOREIGN KEY (lab_test_id) REFERENCES lab_tests(id) ON DELETE RESTRICT"
    )

    execute(
      "ALTER TABLE lab_orders DROP CONSTRAINT lab_orders_patient_visit_id_fkey, ADD CONSTRAINT lab_orders_patient_visit_id_fkey FOREIGN KEY (patient_visit_id) REFERENCES patient_visits(id) ON DELETE NO ACTION",
      "ALTER TABLE lab_orders DROP CONSTRAINT lab_orders_patient_visit_id_fkey, ADD CONSTRAINT lab_orders_patient_visit_id_fkey FOREIGN KEY (patient_visit_id) REFERENCES patient_visits(id) ON DELETE RESTRICT"
    )

    execute(
      "ALTER TABLE lab_tests DROP CONSTRAINT lab_tests_category_id_fkey, ADD CONSTRAINT lab_tests_category_id_fkey FOREIGN KEY (category_id) REFERENCES lab_test_categories(id) ON DELETE NO ACTION",
      "ALTER TABLE lab_tests DROP CONSTRAINT lab_tests_category_id_fkey, ADD CONSTRAINT lab_tests_category_id_fkey FOREIGN KEY (category_id) REFERENCES lab_test_categories(id) ON DELETE RESTRICT"
    )

    execute(
      "ALTER TABLE manufacturer_aggregation_session_items DROP CONSTRAINT manufacturer_aggregation_session_items_manufacturer_serial_id_f, ADD CONSTRAINT manufacturer_aggregation_session_items_manufacturer_serial_id_f FOREIGN KEY (manufacturer_serial_id) REFERENCES manufacturer_serials(id) ON DELETE NO ACTION",
      "ALTER TABLE manufacturer_aggregation_session_items DROP CONSTRAINT manufacturer_aggregation_session_items_manufacturer_serial_id_f, ADD CONSTRAINT manufacturer_aggregation_session_items_manufacturer_serial_id_f FOREIGN KEY (manufacturer_serial_id) REFERENCES manufacturer_serials(id) ON DELETE RESTRICT"
    )

    execute(
      "ALTER TABLE manufacturer_aggregation_session_items DROP CONSTRAINT manufacturer_aggregation_session_items_manufacturer_shipper_ssc, ADD CONSTRAINT manufacturer_aggregation_session_items_manufacturer_shipper_ssc FOREIGN KEY (manufacturer_shipper_sscc_id) REFERENCES manufacturer_shipper_ssccs(id) ON DELETE NO ACTION",
      "ALTER TABLE manufacturer_aggregation_session_items DROP CONSTRAINT manufacturer_aggregation_session_items_manufacturer_shipper_ssc, ADD CONSTRAINT manufacturer_aggregation_session_items_manufacturer_shipper_ssc FOREIGN KEY (manufacturer_shipper_sscc_id) REFERENCES manufacturer_shipper_ssccs(id) ON DELETE RESTRICT"
    )

    execute(
      "ALTER TABLE manufacturer_aggregation_sessions DROP CONSTRAINT manufacturer_aggregation_sessions_manufacturer_batch_id_fkey, ADD CONSTRAINT manufacturer_aggregation_sessions_manufacturer_batch_id_fkey FOREIGN KEY (manufacturer_batch_id) REFERENCES manufacturer_batches(id) ON DELETE NO ACTION",
      "ALTER TABLE manufacturer_aggregation_sessions DROP CONSTRAINT manufacturer_aggregation_sessions_manufacturer_batch_id_fkey, ADD CONSTRAINT manufacturer_aggregation_sessions_manufacturer_batch_id_fkey FOREIGN KEY (manufacturer_batch_id) REFERENCES manufacturer_batches(id) ON DELETE RESTRICT"
    )

    execute(
      "ALTER TABLE manufacturer_aggregation_sessions DROP CONSTRAINT manufacturer_aggregation_sessions_manufacturer_pallet_id_fkey, ADD CONSTRAINT manufacturer_aggregation_sessions_manufacturer_pallet_id_fkey FOREIGN KEY (manufacturer_pallet_id) REFERENCES manufacturer_pallets(id) ON DELETE NO ACTION",
      "ALTER TABLE manufacturer_aggregation_sessions DROP CONSTRAINT manufacturer_aggregation_sessions_manufacturer_pallet_id_fkey, ADD CONSTRAINT manufacturer_aggregation_sessions_manufacturer_pallet_id_fkey FOREIGN KEY (manufacturer_pallet_id) REFERENCES manufacturer_pallets(id) ON DELETE RESTRICT"
    )

    execute(
      "ALTER TABLE manufacturer_aggregation_sessions DROP CONSTRAINT manufacturer_aggregation_sessions_manufacturer_shipper_sscc_id_, ADD CONSTRAINT manufacturer_aggregation_sessions_manufacturer_shipper_sscc_id_ FOREIGN KEY (manufacturer_shipper_sscc_id) REFERENCES manufacturer_shipper_ssccs(id) ON DELETE NO ACTION",
      "ALTER TABLE manufacturer_aggregation_sessions DROP CONSTRAINT manufacturer_aggregation_sessions_manufacturer_shipper_sscc_id_, ADD CONSTRAINT manufacturer_aggregation_sessions_manufacturer_shipper_sscc_id_ FOREIGN KEY (manufacturer_shipper_sscc_id) REFERENCES manufacturer_shipper_ssccs(id) ON DELETE RESTRICT"
    )

    execute(
      "ALTER TABLE manufacturer_generation_operations DROP CONSTRAINT manufacturer_generation_operations_manufacturer_batch_id_fkey, ADD CONSTRAINT manufacturer_generation_operations_manufacturer_batch_id_fkey FOREIGN KEY (manufacturer_batch_id) REFERENCES manufacturer_batches(id) ON DELETE NO ACTION",
      "ALTER TABLE manufacturer_generation_operations DROP CONSTRAINT manufacturer_generation_operations_manufacturer_batch_id_fkey, ADD CONSTRAINT manufacturer_generation_operations_manufacturer_batch_id_fkey FOREIGN KEY (manufacturer_batch_id) REFERENCES manufacturer_batches(id) ON DELETE RESTRICT"
    )

    execute(
      "ALTER TABLE manufacturer_generation_operations DROP CONSTRAINT manufacturer_generation_operations_manufacturer_product_id_fkey, ADD CONSTRAINT manufacturer_generation_operations_manufacturer_product_id_fkey FOREIGN KEY (manufacturer_product_id) REFERENCES manufacturer_products(id) ON DELETE NO ACTION",
      "ALTER TABLE manufacturer_generation_operations DROP CONSTRAINT manufacturer_generation_operations_manufacturer_product_id_fkey, ADD CONSTRAINT manufacturer_generation_operations_manufacturer_product_id_fkey FOREIGN KEY (manufacturer_product_id) REFERENCES manufacturer_products(id) ON DELETE RESTRICT"
    )

    execute(
      "ALTER TABLE manufacturer_generation_requests DROP CONSTRAINT manufacturer_generation_requests_manufacturer_batch_id_fkey, ADD CONSTRAINT manufacturer_generation_requests_manufacturer_batch_id_fkey FOREIGN KEY (manufacturer_batch_id) REFERENCES manufacturer_batches(id) ON DELETE NO ACTION",
      "ALTER TABLE manufacturer_generation_requests DROP CONSTRAINT manufacturer_generation_requests_manufacturer_batch_id_fkey, ADD CONSTRAINT manufacturer_generation_requests_manufacturer_batch_id_fkey FOREIGN KEY (manufacturer_batch_id) REFERENCES manufacturer_batches(id) ON DELETE RESTRICT"
    )

    execute(
      "ALTER TABLE manufacturer_generation_requests DROP CONSTRAINT manufacturer_generation_requests_manufacturer_product_id_fkey, ADD CONSTRAINT manufacturer_generation_requests_manufacturer_product_id_fkey FOREIGN KEY (manufacturer_product_id) REFERENCES manufacturer_products(id) ON DELETE NO ACTION",
      "ALTER TABLE manufacturer_generation_requests DROP CONSTRAINT manufacturer_generation_requests_manufacturer_product_id_fkey, ADD CONSTRAINT manufacturer_generation_requests_manufacturer_product_id_fkey FOREIGN KEY (manufacturer_product_id) REFERENCES manufacturer_products(id) ON DELETE RESTRICT"
    )

    execute(
      "ALTER TABLE manufacturer_shipment_items DROP CONSTRAINT manufacturer_shipment_items_manufacturer_shipper_sscc_id_fkey, ADD CONSTRAINT manufacturer_shipment_items_manufacturer_shipper_sscc_id_fkey FOREIGN KEY (manufacturer_shipper_sscc_id) REFERENCES manufacturer_shipper_ssccs(id) ON DELETE NO ACTION",
      "ALTER TABLE manufacturer_shipment_items DROP CONSTRAINT manufacturer_shipment_items_manufacturer_shipper_sscc_id_fkey, ADD CONSTRAINT manufacturer_shipment_items_manufacturer_shipper_sscc_id_fkey FOREIGN KEY (manufacturer_shipper_sscc_id) REFERENCES manufacturer_shipper_ssccs(id) ON DELETE RESTRICT"
    )

    execute(
      "ALTER TABLE patient_visits DROP CONSTRAINT patient_visits_user_id_fkey, ADD CONSTRAINT patient_visits_user_id_fkey FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE NO ACTION",
      "ALTER TABLE patient_visits DROP CONSTRAINT patient_visits_user_id_fkey, ADD CONSTRAINT patient_visits_user_id_fkey FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE RESTRICT"
    )

    execute(
      "ALTER TABLE payments DROP CONSTRAINT payments_lab_order_id_fkey, ADD CONSTRAINT payments_lab_order_id_fkey FOREIGN KEY (lab_order_id) REFERENCES lab_orders(id) ON DELETE NO ACTION",
      "ALTER TABLE payments DROP CONSTRAINT payments_lab_order_id_fkey, ADD CONSTRAINT payments_lab_order_id_fkey FOREIGN KEY (lab_order_id) REFERENCES lab_orders(id) ON DELETE RESTRICT"
    )

    execute(
      "ALTER TABLE payments DROP CONSTRAINT payments_prescription_id_fkey, ADD CONSTRAINT payments_prescription_id_fkey FOREIGN KEY (prescription_id) REFERENCES prescriptions(id) ON DELETE NO ACTION",
      "ALTER TABLE payments DROP CONSTRAINT payments_prescription_id_fkey, ADD CONSTRAINT payments_prescription_id_fkey FOREIGN KEY (prescription_id) REFERENCES prescriptions(id) ON DELETE RESTRICT"
    )

    execute(
      "ALTER TABLE payments DROP CONSTRAINT payments_sale_id_fkey, ADD CONSTRAINT payments_sale_id_fkey FOREIGN KEY (sale_id) REFERENCES sales(id) ON DELETE NO ACTION",
      "ALTER TABLE payments DROP CONSTRAINT payments_sale_id_fkey, ADD CONSTRAINT payments_sale_id_fkey FOREIGN KEY (sale_id) REFERENCES sales(id) ON DELETE RESTRICT"
    )

    execute(
      "ALTER TABLE payments DROP CONSTRAINT payments_site_id_fkey, ADD CONSTRAINT payments_site_id_fkey FOREIGN KEY (site_id) REFERENCES sites(id) ON DELETE NO ACTION",
      "ALTER TABLE payments DROP CONSTRAINT payments_site_id_fkey, ADD CONSTRAINT payments_site_id_fkey FOREIGN KEY (site_id) REFERENCES sites(id) ON DELETE RESTRICT"
    )

    execute(
      "ALTER TABLE prescription_batch_dispenses DROP CONSTRAINT prescription_batch_dispenses_batch_id_fkey, ADD CONSTRAINT prescription_batch_dispenses_batch_id_fkey FOREIGN KEY (batch_id) REFERENCES batches(id) ON DELETE NO ACTION",
      "ALTER TABLE prescription_batch_dispenses DROP CONSTRAINT prescription_batch_dispenses_batch_id_fkey, ADD CONSTRAINT prescription_batch_dispenses_batch_id_fkey FOREIGN KEY (batch_id) REFERENCES batches(id) ON DELETE RESTRICT"
    )

    execute(
      "ALTER TABLE prescription_batch_dispenses DROP CONSTRAINT prescription_batch_dispenses_prescription_item_id_fkey, ADD CONSTRAINT prescription_batch_dispenses_prescription_item_id_fkey FOREIGN KEY (prescription_item_id) REFERENCES prescription_items(id) ON DELETE NO ACTION",
      "ALTER TABLE prescription_batch_dispenses DROP CONSTRAINT prescription_batch_dispenses_prescription_item_id_fkey, ADD CONSTRAINT prescription_batch_dispenses_prescription_item_id_fkey FOREIGN KEY (prescription_item_id) REFERENCES prescription_items(id) ON DELETE RESTRICT"
    )

    execute(
      "ALTER TABLE prescriptions DROP CONSTRAINT prescriptions_patient_visit_id_fkey, ADD CONSTRAINT prescriptions_patient_visit_id_fkey FOREIGN KEY (patient_visit_id) REFERENCES patient_visits(id) ON DELETE NO ACTION",
      "ALTER TABLE prescriptions DROP CONSTRAINT prescriptions_patient_visit_id_fkey, ADD CONSTRAINT prescriptions_patient_visit_id_fkey FOREIGN KEY (patient_visit_id) REFERENCES patient_visits(id) ON DELETE RESTRICT"
    )

    execute(
      "ALTER TABLE recall_holders DROP CONSTRAINT recall_holders_batch_id_fkey, ADD CONSTRAINT recall_holders_batch_id_fkey FOREIGN KEY (batch_id) REFERENCES batches(id) ON DELETE NO ACTION",
      "ALTER TABLE recall_holders DROP CONSTRAINT recall_holders_batch_id_fkey, ADD CONSTRAINT recall_holders_batch_id_fkey FOREIGN KEY (batch_id) REFERENCES batches(id) ON DELETE RESTRICT"
    )

    execute(
      "ALTER TABLE recall_holders DROP CONSTRAINT recall_holders_organization_id_fkey, ADD CONSTRAINT recall_holders_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES organizations(id) ON DELETE CASCADE",
      "ALTER TABLE recall_holders DROP CONSTRAINT recall_holders_organization_id_fkey, ADD CONSTRAINT recall_holders_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES organizations(id) ON DELETE RESTRICT"
    )

    execute(
      "ALTER TABLE receiving_discrepancies DROP CONSTRAINT receiving_discrepancies_organization_id_fkey, ADD CONSTRAINT receiving_discrepancies_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES organizations(id) ON DELETE CASCADE",
      "ALTER TABLE receiving_discrepancies DROP CONSTRAINT receiving_discrepancies_organization_id_fkey, ADD CONSTRAINT receiving_discrepancies_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES organizations(id) ON DELETE RESTRICT"
    )

    execute(
      "ALTER TABLE receiving_discrepancies DROP CONSTRAINT receiving_discrepancies_product_id_fkey, ADD CONSTRAINT receiving_discrepancies_product_id_fkey FOREIGN KEY (product_id) REFERENCES products(id) ON DELETE NO ACTION",
      "ALTER TABLE receiving_discrepancies DROP CONSTRAINT receiving_discrepancies_product_id_fkey, ADD CONSTRAINT receiving_discrepancies_product_id_fkey FOREIGN KEY (product_id) REFERENCES products(id) ON DELETE RESTRICT"
    )

    execute(
      "ALTER TABLE receiving_discrepancies DROP CONSTRAINT receiving_discrepancies_site_id_fkey, ADD CONSTRAINT receiving_discrepancies_site_id_fkey FOREIGN KEY (site_id) REFERENCES sites(id) ON DELETE NO ACTION",
      "ALTER TABLE receiving_discrepancies DROP CONSTRAINT receiving_discrepancies_site_id_fkey, ADD CONSTRAINT receiving_discrepancies_site_id_fkey FOREIGN KEY (site_id) REFERENCES sites(id) ON DELETE RESTRICT"
    )

    execute(
      "ALTER TABLE requisition_fulfillments DROP CONSTRAINT requisition_fulfillments_dispatched_batch_id_fkey, ADD CONSTRAINT requisition_fulfillments_dispatched_batch_id_fkey FOREIGN KEY (dispatched_batch_id) REFERENCES batches(id) ON DELETE NO ACTION",
      "ALTER TABLE requisition_fulfillments DROP CONSTRAINT requisition_fulfillments_dispatched_batch_id_fkey, ADD CONSTRAINT requisition_fulfillments_dispatched_batch_id_fkey FOREIGN KEY (dispatched_batch_id) REFERENCES batches(id) ON DELETE RESTRICT"
    )

    execute(
      "ALTER TABLE requisition_fulfillments DROP CONSTRAINT requisition_fulfillments_organization_id_fkey, ADD CONSTRAINT requisition_fulfillments_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES organizations(id) ON DELETE CASCADE",
      "ALTER TABLE requisition_fulfillments DROP CONSTRAINT requisition_fulfillments_organization_id_fkey, ADD CONSTRAINT requisition_fulfillments_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES organizations(id) ON DELETE RESTRICT"
    )

    execute(
      "ALTER TABLE requisition_fulfillments DROP CONSTRAINT requisition_fulfillments_requisition_line_id_fkey, ADD CONSTRAINT requisition_fulfillments_requisition_line_id_fkey FOREIGN KEY (requisition_line_id) REFERENCES requisition_lines(id) ON DELETE NO ACTION",
      "ALTER TABLE requisition_fulfillments DROP CONSTRAINT requisition_fulfillments_requisition_line_id_fkey, ADD CONSTRAINT requisition_fulfillments_requisition_line_id_fkey FOREIGN KEY (requisition_line_id) REFERENCES requisition_lines(id) ON DELETE RESTRICT"
    )

    execute(
      "ALTER TABLE requisition_fulfillments DROP CONSTRAINT requisition_fulfillments_source_batch_id_fkey, ADD CONSTRAINT requisition_fulfillments_source_batch_id_fkey FOREIGN KEY (source_batch_id) REFERENCES batches(id) ON DELETE NO ACTION",
      "ALTER TABLE requisition_fulfillments DROP CONSTRAINT requisition_fulfillments_source_batch_id_fkey, ADD CONSTRAINT requisition_fulfillments_source_batch_id_fkey FOREIGN KEY (source_batch_id) REFERENCES batches(id) ON DELETE RESTRICT"
    )

    execute(
      "ALTER TABLE requisition_lines DROP CONSTRAINT requisition_lines_organization_id_fkey, ADD CONSTRAINT requisition_lines_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES organizations(id) ON DELETE CASCADE",
      "ALTER TABLE requisition_lines DROP CONSTRAINT requisition_lines_organization_id_fkey, ADD CONSTRAINT requisition_lines_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES organizations(id) ON DELETE RESTRICT"
    )

    execute(
      "ALTER TABLE requisition_lines DROP CONSTRAINT requisition_lines_product_id_fkey, ADD CONSTRAINT requisition_lines_product_id_fkey FOREIGN KEY (product_id) REFERENCES products(id) ON DELETE NO ACTION",
      "ALTER TABLE requisition_lines DROP CONSTRAINT requisition_lines_product_id_fkey, ADD CONSTRAINT requisition_lines_product_id_fkey FOREIGN KEY (product_id) REFERENCES products(id) ON DELETE RESTRICT"
    )

    execute(
      "ALTER TABLE requisitions DROP CONSTRAINT requisitions_organization_id_fkey, ADD CONSTRAINT requisitions_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES organizations(id) ON DELETE CASCADE",
      "ALTER TABLE requisitions DROP CONSTRAINT requisitions_organization_id_fkey, ADD CONSTRAINT requisitions_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES organizations(id) ON DELETE RESTRICT"
    )

    execute(
      "ALTER TABLE requisitions DROP CONSTRAINT requisitions_product_id_fkey, ADD CONSTRAINT requisitions_product_id_fkey FOREIGN KEY (product_id) REFERENCES products(id) ON DELETE NO ACTION",
      "ALTER TABLE requisitions DROP CONSTRAINT requisitions_product_id_fkey, ADD CONSTRAINT requisitions_product_id_fkey FOREIGN KEY (product_id) REFERENCES products(id) ON DELETE RESTRICT"
    )

    execute(
      "ALTER TABLE requisitions DROP CONSTRAINT requisitions_requested_by_id_fkey, ADD CONSTRAINT requisitions_requested_by_id_fkey FOREIGN KEY (requested_by_id) REFERENCES users(id) ON DELETE NO ACTION",
      "ALTER TABLE requisitions DROP CONSTRAINT requisitions_requested_by_id_fkey, ADD CONSTRAINT requisitions_requested_by_id_fkey FOREIGN KEY (requested_by_id) REFERENCES users(id) ON DELETE RESTRICT"
    )

    execute(
      "ALTER TABLE requisitions DROP CONSTRAINT requisitions_site_id_fkey, ADD CONSTRAINT requisitions_site_id_fkey FOREIGN KEY (site_id) REFERENCES sites(id) ON DELETE NO ACTION",
      "ALTER TABLE requisitions DROP CONSTRAINT requisitions_site_id_fkey, ADD CONSTRAINT requisitions_site_id_fkey FOREIGN KEY (site_id) REFERENCES sites(id) ON DELETE RESTRICT"
    )

    execute(
      "ALTER TABLE sale_batch_dispenses DROP CONSTRAINT sale_batch_dispenses_batch_id_fkey, ADD CONSTRAINT sale_batch_dispenses_batch_id_fkey FOREIGN KEY (batch_id) REFERENCES batches(id) ON DELETE NO ACTION",
      "ALTER TABLE sale_batch_dispenses DROP CONSTRAINT sale_batch_dispenses_batch_id_fkey, ADD CONSTRAINT sale_batch_dispenses_batch_id_fkey FOREIGN KEY (batch_id) REFERENCES batches(id) ON DELETE RESTRICT"
    )

    execute(
      "ALTER TABLE sale_batch_dispenses DROP CONSTRAINT sale_batch_dispenses_sale_item_id_fkey, ADD CONSTRAINT sale_batch_dispenses_sale_item_id_fkey FOREIGN KEY (sale_item_id) REFERENCES sale_items(id) ON DELETE NO ACTION",
      "ALTER TABLE sale_batch_dispenses DROP CONSTRAINT sale_batch_dispenses_sale_item_id_fkey, ADD CONSTRAINT sale_batch_dispenses_sale_item_id_fkey FOREIGN KEY (sale_item_id) REFERENCES sale_items(id) ON DELETE RESTRICT"
    )

    execute(
      "ALTER TABLE sale_items DROP CONSTRAINT sale_items_product_id_fkey, ADD CONSTRAINT sale_items_product_id_fkey FOREIGN KEY (product_id) REFERENCES products(id) ON DELETE NO ACTION",
      "ALTER TABLE sale_items DROP CONSTRAINT sale_items_product_id_fkey, ADD CONSTRAINT sale_items_product_id_fkey FOREIGN KEY (product_id) REFERENCES products(id) ON DELETE RESTRICT"
    )

    execute(
      "ALTER TABLE sale_items DROP CONSTRAINT sale_items_sale_id_fkey, ADD CONSTRAINT sale_items_sale_id_fkey FOREIGN KEY (sale_id) REFERENCES sales(id) ON DELETE NO ACTION",
      "ALTER TABLE sale_items DROP CONSTRAINT sale_items_sale_id_fkey, ADD CONSTRAINT sale_items_sale_id_fkey FOREIGN KEY (sale_id) REFERENCES sales(id) ON DELETE RESTRICT"
    )

    execute(
      "ALTER TABLE sales DROP CONSTRAINT sales_site_id_fkey, ADD CONSTRAINT sales_site_id_fkey FOREIGN KEY (site_id) REFERENCES sites(id) ON DELETE NO ACTION",
      "ALTER TABLE sales DROP CONSTRAINT sales_site_id_fkey, ADD CONSTRAINT sales_site_id_fkey FOREIGN KEY (site_id) REFERENCES sites(id) ON DELETE RESTRICT"
    )

    execute(
      "ALTER TABLE sites DROP CONSTRAINT sites_contract_manufacturer_id_fkey, ADD CONSTRAINT sites_contract_manufacturer_id_fkey FOREIGN KEY (contract_manufacturer_id) REFERENCES contract_manufacturers(id) ON DELETE NO ACTION",
      "ALTER TABLE sites DROP CONSTRAINT sites_contract_manufacturer_id_fkey, ADD CONSTRAINT sites_contract_manufacturer_id_fkey FOREIGN KEY (contract_manufacturer_id) REFERENCES contract_manufacturers(id) ON DELETE RESTRICT"
    )

    execute(
      "ALTER TABLE stock_take_items DROP CONSTRAINT stock_take_items_batch_id_fkey, ADD CONSTRAINT stock_take_items_batch_id_fkey FOREIGN KEY (batch_id) REFERENCES batches(id) ON DELETE NO ACTION",
      "ALTER TABLE stock_take_items DROP CONSTRAINT stock_take_items_batch_id_fkey, ADD CONSTRAINT stock_take_items_batch_id_fkey FOREIGN KEY (batch_id) REFERENCES batches(id) ON DELETE RESTRICT"
    )

    execute(
      "ALTER TABLE stock_take_items DROP CONSTRAINT stock_take_items_counted_by_id_fkey, ADD CONSTRAINT stock_take_items_counted_by_id_fkey FOREIGN KEY (counted_by_id) REFERENCES users(id) ON DELETE NO ACTION",
      "ALTER TABLE stock_take_items DROP CONSTRAINT stock_take_items_counted_by_id_fkey, ADD CONSTRAINT stock_take_items_counted_by_id_fkey FOREIGN KEY (counted_by_id) REFERENCES users(id) ON DELETE RESTRICT"
    )

    execute(
      "ALTER TABLE stock_take_items DROP CONSTRAINT stock_take_items_organization_id_fkey, ADD CONSTRAINT stock_take_items_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES organizations(id) ON DELETE CASCADE",
      "ALTER TABLE stock_take_items DROP CONSTRAINT stock_take_items_organization_id_fkey, ADD CONSTRAINT stock_take_items_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES organizations(id) ON DELETE RESTRICT"
    )

    execute(
      "ALTER TABLE stock_takes DROP CONSTRAINT stock_takes_finalized_by_id_fkey, ADD CONSTRAINT stock_takes_finalized_by_id_fkey FOREIGN KEY (finalized_by_id) REFERENCES users(id) ON DELETE NO ACTION",
      "ALTER TABLE stock_takes DROP CONSTRAINT stock_takes_finalized_by_id_fkey, ADD CONSTRAINT stock_takes_finalized_by_id_fkey FOREIGN KEY (finalized_by_id) REFERENCES users(id) ON DELETE RESTRICT"
    )

    execute(
      "ALTER TABLE stock_takes DROP CONSTRAINT stock_takes_organization_id_fkey, ADD CONSTRAINT stock_takes_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES organizations(id) ON DELETE CASCADE",
      "ALTER TABLE stock_takes DROP CONSTRAINT stock_takes_organization_id_fkey, ADD CONSTRAINT stock_takes_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES organizations(id) ON DELETE RESTRICT"
    )

    execute(
      "ALTER TABLE stock_takes DROP CONSTRAINT stock_takes_site_id_fkey, ADD CONSTRAINT stock_takes_site_id_fkey FOREIGN KEY (site_id) REFERENCES sites(id) ON DELETE NO ACTION",
      "ALTER TABLE stock_takes DROP CONSTRAINT stock_takes_site_id_fkey, ADD CONSTRAINT stock_takes_site_id_fkey FOREIGN KEY (site_id) REFERENCES sites(id) ON DELETE RESTRICT"
    )

    execute(
      "ALTER TABLE stock_takes DROP CONSTRAINT stock_takes_started_by_id_fkey, ADD CONSTRAINT stock_takes_started_by_id_fkey FOREIGN KEY (started_by_id) REFERENCES users(id) ON DELETE NO ACTION",
      "ALTER TABLE stock_takes DROP CONSTRAINT stock_takes_started_by_id_fkey, ADD CONSTRAINT stock_takes_started_by_id_fkey FOREIGN KEY (started_by_id) REFERENCES users(id) ON DELETE RESTRICT"
    )

    execute(
      "ALTER TABLE wallet_entries DROP CONSTRAINT wallet_entries_payment_id_fkey, ADD CONSTRAINT wallet_entries_payment_id_fkey FOREIGN KEY (payment_id) REFERENCES payments(id) ON DELETE NO ACTION",
      "ALTER TABLE wallet_entries DROP CONSTRAINT wallet_entries_payment_id_fkey, ADD CONSTRAINT wallet_entries_payment_id_fkey FOREIGN KEY (payment_id) REFERENCES payments(id) ON DELETE RESTRICT"
    )

    execute(
      "ALTER TABLE wallet_entries DROP CONSTRAINT wallet_entries_site_id_fkey, ADD CONSTRAINT wallet_entries_site_id_fkey FOREIGN KEY (site_id) REFERENCES sites(id) ON DELETE NO ACTION",
      "ALTER TABLE wallet_entries DROP CONSTRAINT wallet_entries_site_id_fkey, ADD CONSTRAINT wallet_entries_site_id_fkey FOREIGN KEY (site_id) REFERENCES sites(id) ON DELETE RESTRICT"
    )
  end
end
