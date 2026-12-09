import { compareMasterData as compare, ReferenceSnapshot, MasterSnapshot } from './master-data.discrepancy';
const ref=(fields:MasterSnapshot, extra:Partial<ReferenceSnapshot>={}):ReferenceSnapshot=>({source:'TTAC',referenceId:'example',complete:true,identity:'confirmed',evidence:['INDEPENDENT_IDENTITY_REVIEW'],fields,...extra});
describe('Master data discrepancy',()=>{
 it.each([['57','13'],['57','56'],['9','33'],['58','60']])('distinguishes shapes %s and %s',(a,b)=>expect(compare({shapeId:a},[ref({shapeId:b})])[0]).toMatchObject({status:'DIFFERENT',proposed:b,bulkEligible:false}));
 it('fills zero generic code only as proposal',()=>expect(compare({genericCode:'00000'},[ref({genericCode:'1897'})])[0]).toMatchObject({status:'MISSING',requiresApproval:true}));
 it('recognizes code formatting',()=>expect(compare({genericCode:'01897'},[ref({genericCode:'1897'})])[0].status).toBe('FORMAT_ONLY'));
 it('preserves local information absent from reference',()=>expect(compare({unit:'2%/30G'},[ref({})])).toEqual([]));
 it('does not silently remove package context',()=>expect(compare({unit:'2%/30G'},[ref({unit:'2%'})])[0]).toMatchObject({status:'DIFFERENT',proposed:null}));
 it('recognizes equivalent notation',()=>expect(compare({unit:'0.1%/5ML'},[ref({unit:'0.1% 5ML'})])[0].status).toBe('FORMAT_ONLY'));
 it('blocks conflicting sources',()=>expect(compare({shapeId:'57'},[ref({shapeId:'13'}),ref({shapeId:'56'},{source:'BEHDASHT'})])[0]).toMatchObject({status:'REFERENCE_CONFLICT',proposed:null}));
 it('blocks incomplete source',()=>expect(compare({},[ref({shapeId:'13'},{complete:false})])[0].proposed).toBeNull());
 it('blocks uncertain identity',()=>expect(compare({},[ref({shapeId:'13'},{identity:'candidate'})])[0].proposed).toBeNull());
 it('does not trust internal reference alone',()=>expect(compare({},[ref({shapeId:'13'},{source:'BEHDASHT'})])[0].proposed).toBeNull());
 it('requires identity evidence',()=>expect(compare({},[ref({shapeId:'13'},{evidence:[]})])[0].proposed).toBeNull());
 it('ignores unknown reference shape',()=>expect(compare({shapeId:'57'},[ref({shapeId:'9999'})])).toEqual([]));
 it('does not report identical fields',()=>expect(compare({shapeId:'57'},[ref({shapeId:'57'})])).toEqual([]));
 it('never enables bulk approval',()=>expect(compare({},[ref({genericCode:'1897',unit:'100MG',shapeId:'58'})]).every(x=>!x.bulkEligible&&x.requiresApproval)).toBe(true));
});