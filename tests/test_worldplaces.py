"""Public place lookups are exercised with in-memory responses, never a live provider."""
import asyncio
import json
import unittest
from unittest.mock import AsyncMock,patch

from test_workspace import model,server,TOKEN
import worldplaces as geo


def question(n,name,city='曼彻斯特'):
    return dict(number=n,name=name,locality=city,queries=[name],hints=['靠近运河，原文仅供核对'],
                neighbors=[],candidates=[],sources=[])


def venue(name='Museum',country='GB',lon=-2.24,lat=53.48,kind='museum'):
    return {'properties':{'name':name,'countrycode':country,'osm_value':kind,'city':'Manchester'},
            'geometry':{'coordinates':[lon,lat]}}


class AtlasTests(unittest.TestCase):
    def test_region_and_local_name_variants(self):
        for name,expected in [('英国曼彻斯特','GB'),('Manchester UK','GB'),('曼徹斯特','GB'),
                              ('美国曼彻斯特','US'),('纽约','US'),('纽约市','US'),
                              ('东京','JP'),('大阪府','JP'),('東京','JP'),('京都市','JP'),('首尔','KR'),
                              ('华盛顿','US'),('法国巴黎','FR'),('加拿大伦敦','CA'),('普吉岛','TH')]:
            with self.subTest(city=name):
                self.assertEqual(geo.resolve_city(name).region,expected)
        self.assertEqual('US',geo.resolve_city('Manchester','A tour in the United States').region)
        self.assertEqual('CA',geo.resolve_city('伦敦','去加拿大的伦敦').region)
        self.assertEqual('Europe/London',geo.resolve_city('曼彻斯特').zone)
        for label in ['上海','青岛市','连云港','根本没有这个城市','']:
            self.assertIsNone(geo.resolve_city(label))

    def test_coordinates_require_a_primary_page_near_the_named_city(self):
        city=geo.resolve_city('Manchester')
        data={'query':{'normalized':[{'from':'museum','to':'Museum'}],
                       'redirects':[{'from':'Museum','to':'Museum of Manchester'}],
                       'pages':[{'title':'Museum of Manchester','ns':0,'coordinates':[
                           {'lat':53.5,'lon':-2.2,'primary':False},
                           {'lat':53.5,'lon':-2.3,'primary':True,'globe':'mars'},
                           {'lat':31.2,'lon':121.5,'primary':True},
                           {'lat':53.48,'lon':-2.24,'primary':True}]}]}}
        pins=geo.wiki_pins(data,{'museum':[(3,city),(7,geo.resolve_city('美国曼彻斯特'))]})
        self.assertEqual(list(pins),[3])
        self.assertEqual(pins[3]['lon'],-2.24)
        self.assertIsNone(geo.pin(city,True,-2.24,'Test','osm'))
        self.assertIsNone(geo.pin(city,53.0,float('nan'),'Test','osm'))
        self.assertIsNone(geo.pin(city,53.5,181,'Test','osm'))
        self.assertNotIn(2,geo.wiki_pins(data,{'Other':[(2,city)]}))

    def test_same_name_in_another_country_or_branch_is_not_a_match(self):
        city=geo.resolve_city('Manchester')
        def choose(*choices):
            return geo.photon_pins({'features':list(choices)},city,['Museum'])
        self.assertIsNone(choose(venue(country='US'),venue(lat=40),venue(kind='parking')))
        self.assertIsNone(choose(venue(),venue(lat=53.52)))
        self.assertIsNone(choose(venue('Another attraction')))
        result=choose(venue(),venue('Museum Garden',lat=53.49))
        self.assertEqual('Museum',result['name'])
        self.assertEqual('osm',result['origin'])

    def test_public_aliases_only(self):
        for value in ['我家','联系人 123456789','https://example.org','52.00,-2.00','xsec_token',
                      '100000','Codex prompt','联系我','中学宿舍',100]:
            self.assertFalse(geo.safe_alias(value))
        for value in ['Manchester Art Gallery',"King's College",'Musée du Louvre','国立新美術館']:
            self.assertTrue(geo.safe_alias(value))


class OverseasServiceTests(unittest.IsolatedAsyncioTestCase):
    def setUp(self):
        self.db=model.Store(':memory:')
        self.addCleanup(self.db.db.close)
        self.ws=server.Workspace(self.db)
        self.api=self.ws.handle
        self.geo=self.ws.world
        self.initial=question(1,'Central Library')
        self.pending=question(2,'曼彻斯特美术馆')
        self.done=b'{"type":"item.completed","item":{"type":"agent_message"}}\n{"type":"turn.completed"}'
        self.answer={'names':[dict(number=2,aliases=['Manchester Art Gallery','https://invalid'])]}
        self.cli=AsyncMock(return_value=(self.done,json.dumps(self.answer)))
        patcher=patch.object(geo.writer,'run_codex',self.cli)
        patcher.start()
        self.addCleanup(patcher.stop)

    async def lookup(self,places,stage='all'):
        return await self.api('worldPlaces',dict(id='city',batch=dict(places=places,searchID='',stage=stage)))

    async def test_country_only_itinerary_requires_a_cluster_of_exact_local_names(self):
        ident='f'*24
        names=['Edensor','Chatsworth House','Bakewell','The Wrong Branch']
        points=[(53.23,-1.63),(53.23,-1.61),(53.21,-1.67),(48.85,2.35)]
        result={'request':{'mode':'codex','query':'行程仅供本机使用'},
                'windows':[dict(kind='map',rows=[dict(label=name,locality='英格兰',text='不外传') for name in names])]}
        self.db.save('insert into searches values(?,?,?)',ident,1000,json.dumps(result))
        data={'query':{'pages':[{'ns':0,'title':label,'coordinates':[dict(primary=True,lat=lat,lon=lon)]}
                        for label,(lat,lon) in zip(names,points)]}}
        fake=AsyncMock(return_value=data)
        with patch.object(self.geo,'send',fake):
            p={'localities':['英格兰'],'searchID':ident}
            self.assertEqual((await self.api('worldAreas',p))['cities']['英格兰']['region'],'GB')
            self.assertEqual((await self.api('worldAreas',p))['cities']['英格兰']['zone'],'Europe/London')
            found=await self.api('worldPlaces',dict(id='uk',batch=dict(searchID=ident,stage='initial',
                        places=[question(i+1,name,'英格兰') for i,name in enumerate(names[:3])])))
            self.assertEqual([r['name'] for r in found['pins']],names[:3])
            self.assertEqual(fake.await_count,1)
            self.assertNotIn('不外传',str(fake.await_args))
            self.assertNotIn('行程',str(fake.await_args))
            self.assertIsNone(geo.regional_anchor(data,names[:1]+names[-1:],'GB','英格兰'))
            self.assertIsNone(geo.regional_anchor(data,names,'FR','法国'))
            # A generic country with no saved map must not trigger a network scan.
            self.assertEqual((await self.api('worldAreas',dict(p,searchID='e'*24)))['cities'],{})
            self.assertEqual(fake.await_count,1)

    async def test_stages_translation_and_cache_keep_context_out_of_vendor_queries(self):
        requests=[]
        async def fetch(client,url,params):
            self.assertEqual(geo.WIKI,url)
            requests.append(params)
            titles=params['titles'].split('|')
            return {'query':{'pages':[{'ns':0,'title':title,'coordinates':[
                dict(primary=True,globe='earth',lat=53.48,lon=-2.24)]} for title in titles if title in (
                'Central Library, Manchester','Manchester Art Gallery')]}}
        with patch.object(self.geo,'send',side_effect=fetch):
            first=await self.lookup([self.initial,self.pending],'initial')
            self.assertEqual([1],[p['number'] for p in first['pins']])
            self.cli.assert_not_awaited()
            second=await self.lookup([self.pending],'complete')
            self.assertEqual('Manchester Art Gallery',second['pins'][0]['name'])
            self.cli.assert_awaited_once()
            prompt=self.cli.await_args.args[0].decode()
            self.assertIn('靠近运河',prompt)
            self.assertIn('GB',prompt)
            self.assertNotIn(TOKEN,prompt)
            self.assertNotIn('原文仅供核对',str(requests))
            self.assertNotIn('https://invalid',str(requests))
            self.assertNotIn('hints',str(requests))
            cached=await self.lookup([self.initial,self.pending])
            self.assertEqual([1,2],[p['number'] for p in cached['pins']])
            self.assertEqual(2,len(requests))
            self.assertFalse(self.geo.jobs)

    async def test_unrecognized_public_name_does_not_block_other_valid_stops(self):
        result=await self.api('worldAreas',{'localities':['东京','曼彻斯特','大连'],'searchID':''})
        self.assertEqual({'东京','曼彻斯特'},set(result['cities']))
        async def fetch(client,url,params):
            self.assertNotIn('12345',params['titles'])
            return {'query':{'pages':[{'ns':0,'title':'Central Library','coordinates':[
                dict(primary=True,lat=53.48,lon=-2.24)]}]}}
        with patch.object(self.geo,'send',side_effect=fetch):
            result=await self.lookup([self.initial,question(2,'Test 12345'),question(3,'Library','未知测试城市')])
        self.assertEqual(1,len(result['pins']))
        self.cli.assert_not_awaited()

    async def test_network_failure_or_no_credentials_keeps_an_empty_honest_result(self):
        self.cli.side_effect=RuntimeError('No login')
        with patch.object(self.geo,'send',side_effect=geo.httpx.ConnectError('offline')):
            failed=await self.lookup([self.pending])
        self.assertEqual({'pins':[],'offline':True},failed)
        self.assertFalse(self.geo.cache)
        with patch.object(self.geo,'send',return_value={'features':[venue('Central Library')]}):
            recovered=await self.lookup([self.initial])
        self.assertEqual('osm',recovered['pins'][0]['origin'])

    async def test_invalid_client_data_never_runs_tools_or_network(self):
        with patch.object(self.geo,'send',new_callable=AsyncMock) as remote:
            for places in [[self.initial]*2,[dict(self.initial,queries=['Other'])],
                           [question(2,'地址','连云港')],[question(1,'https://example.invalid')],
                           [dict(self.pending,lat=0)]]:
                with self.assertRaises(ValueError):
                    await self.lookup(places)
            remote.assert_not_awaited()
        self.cli.assert_not_awaited()

    async def test_job_cancellation_cannot_fill_cache(self):
        begun=asyncio.Event()
        async def hold(*args):
            begun.set()
            await asyncio.Event().wait()
        with patch.object(self.geo,'send',side_effect=hold):
            job=asyncio.create_task(self.lookup([self.initial]))
            await asyncio.wait_for(begun.wait(),2)
            with self.assertRaises(ValueError):await self.lookup([self.initial])
            await self.api('stopWorld',dict(id='city'))
            with self.assertRaisesRegex(ValueError,'已停止'):await job
        self.assertFalse(self.geo.jobs)
        self.assertFalse(self.geo.cache)
