import os
import tempfile
import unittest
from pathlib import Path

_tmp = tempfile.TemporaryDirectory()
os.environ['DATABASE_PATH'] = str(Path(_tmp.name) / 'test.db')

from app import app  # noqa: E402


class TrackerApiTests(unittest.TestCase):
    def setUp(self):
        app.config['TESTING'] = True
        self.client = app.test_client()
        response = self.client.post('/api/v1/register')
        self.assertEqual(response.status_code, 201)
        self.owner_token = response.get_json()['owner_token']
        self.headers = {'Authorization': f'Bearer {self.owner_token}', 'Content-Type': 'application/json'}

    def test_create_session_and_consent_location_flow(self):
        created = self.client.post('/api/v1/sessions', headers=self.headers, json={'duration_minutes': 30})
        self.assertEqual(created.status_code, 201)
        payload = created.get_json()
        self.assertIn('/s/', payload['share_url'])
        self.assertEqual(payload['status'], 'waiting')

        # Merely opening the page does not publish a location.
        page = self.client.get(payload['share_url'].replace('http://localhost', ''))
        self.assertEqual(page.status_code, 200)
        current = self.client.get(f"/api/v1/sessions/{payload['id']}", headers=self.headers).get_json()
        self.assertIsNone(current['latitude'])

        # Location endpoint only becomes active when the recipient explicitly submits a GPS update.
        token = payload['share_url'].rsplit('/', 1)[-1]
        update = self.client.post(f'/api/v1/public/{token}/location', json={
            'latitude': 18.5204, 'longitude': 73.8567, 'accuracy': 12.5
        })
        self.assertEqual(update.status_code, 200)
        current = self.client.get(f"/api/v1/sessions/{payload['id']}", headers=self.headers).get_json()
        self.assertEqual(current['status'], 'sharing')
        self.assertAlmostEqual(current['latitude'], 18.5204)

    def test_invalid_owner_token_is_rejected(self):
        response = self.client.get('/api/v1/sessions', headers={'Authorization': 'Bearer not-a-real-token'})
        self.assertEqual(response.status_code, 401)

    def test_invalid_coordinates_are_rejected(self):
        created = self.client.post('/api/v1/sessions', headers=self.headers, json={'duration_minutes': 15}).get_json()
        token = created['share_url'].rsplit('/', 1)[-1]
        response = self.client.post(f'/api/v1/public/{token}/location', json={'latitude': 999, 'longitude': 10})
        self.assertEqual(response.status_code, 400)


if __name__ == '__main__':
    unittest.main()
