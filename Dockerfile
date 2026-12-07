# Server image: official ERPNext + the Tillpost app. Used by docker-compose.yml.
FROM frappe/erpnext:v16.37.0
USER frappe
COPY --chown=frappe:root backend /home/frappe/frappe-bench/apps/tillpost
COPY --chown=frappe:root demo/seed_demo.py /home/frappe/frappe-bench/demo/seed_demo.py
RUN /home/frappe/frappe-bench/env/bin/pip install --no-cache-dir -e /home/frappe/frappe-bench/apps/tillpost \
 && /home/frappe/frappe-bench/env/bin/python -c "import tillpost"
