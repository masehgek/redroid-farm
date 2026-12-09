import com.android.tools.smali.dexlib2.*;
import com.android.tools.smali.dexlib2.iface.*;
import com.android.tools.smali.dexlib2.iface.instruction.*;
import com.android.tools.smali.dexlib2.iface.reference.*;
import com.android.tools.smali.dexlib2.immutable.*;
import com.android.tools.smali.dexlib2.immutable.instruction.*;
import com.android.tools.smali.dexlib2.immutable.reference.ImmutableMethodReference;
import com.android.tools.smali.dexlib2.writer.pool.DexPool;
import java.util.*;

public class PatchDex {
  public static void main(String[] a) throws Exception {
    DexFile dex = DexFileFactory.loadDexFile(new java.io.File(a[0]), null);
    Opcodes ops = dex.getOpcodes();
    List<ClassDef> classes = new ArrayList<>();
    int sz=0, en=0, eid=0;
    for (ClassDef c : dex.getClasses()) {
      if (!c.getType().equals("Lcom/android/settings/deviceinfo/simstatus/SlotSimStatus;")
          && !c.getType().equals("Lcom/android/settings/deviceinfo/simstatus/SimStatusPreferenceController;")
          && !c.getType().equals("Lcom/android/settings/deviceinfo/simstatus/SimEidPreferenceController;")) {
        classes.add(c); continue;
      }
      List<Method> direct = new ArrayList<>(), virt = new ArrayList<>();
      boolean isSize = c.getType().endsWith("SlotSimStatus;");
      for (Method m : c.getDirectMethods()) {
        Method o=m; MethodImplementation im=m.getImplementation();
        if (isSize && im!=null && m.getName().equals("size")) { MethodImplementation ni=patchSize(im); if(ni!=null){o=copy(m,ni); sz++;} }
        direct.add(o);
      }
      for (Method m : c.getVirtualMethods()) {
        Method o=m; MethodImplementation im=m.getImplementation();
        if (isSize && im!=null && m.getName().equals("size")) { MethodImplementation ni=patchSize(im); if(ni!=null){o=copy(m,ni); sz++;} }
        if (!isSize && im!=null && m.getName().equals("updateStateBySlot")) { MethodImplementation ni=patchEnabled(im); if(ni!=null){o=copy(m,ni); en++;} }
        virt.add(o);
      }
      classes.add(new ImmutableClassDef(c.getType(), c.getAccessFlags(), c.getSuperclass(), c.getInterfaces(), c.getSourceFile(), c.getAnnotations(), c.getStaticFields(), c.getInstanceFields(), direct, virt));
    }
    final List<ClassDef> out = classes;
    DexFile od = new DexFile(){ public Set<? extends ClassDef> getClasses(){ return new LinkedHashSet<>(out);} public Opcodes getOpcodes(){return ops;} };
    DexPool.writeTo(a[1], od);
    System.out.println("size_patched="+sz+" enabled_patched="+en+" eid_patched="+eid);
  }

  static Method copy(Method m, MethodImplementation impl) {
    return new ImmutableMethod(m.getDefiningClass(), m.getName(), m.getParameters(), m.getReturnType(), m.getAccessFlags(), m.getAnnotations(), m.getHiddenApiRestrictions(), impl);
  }
  static MethodImplementation rebuild(MethodImplementation impl, List<Instruction> ins) {
    return new ImmutableMethodImplementation(impl.getRegisterCount(), ins, impl.getTryBlocks(), impl.getDebugItems());
  }
  static MethodImplementation patchSize(MethodImplementation impl) {
    List<Instruction> ins = new ArrayList<>();
    for (Instruction i : impl.getInstructions()) ins.add(i);
    boolean f=false, g=false;
    for (int k=0;k<ins.size();k++) {
      Instruction i = ins.get(k);
      if (!f && i.getOpcode()==Opcode.IGET_OBJECT && i instanceof ReferenceInstruction
          && ((ReferenceInstruction)i).getReference() instanceof FieldReference
          && ((FieldReference)((ReferenceInstruction)i).getReference()).getName().equals("mNumberOfSlots")) { f=true; continue; }
      if (f && !g && i.getOpcode()==Opcode.INVOKE_VIRTUAL && i instanceof ReferenceInstruction
          && ((ReferenceInstruction)i).getReference() instanceof MethodReference
          && ((MethodReference)((ReferenceInstruction)i).getReference()).getName().equals("get")) { g=true; continue; }
      if (g && i.getOpcode()==Opcode.MOVE_RESULT) {
        int r = ((OneRegisterInstruction)i).getRegisterA();
        ins.set(k, new ImmutableInstruction11n(Opcode.CONST_4, r, 1));
        return rebuild(impl, ins);
      }
    }
    return null;
  }
  static MethodImplementation patchEnabled(MethodImplementation impl) {
    List<Instruction> ins = new ArrayList<>();
    for (Instruction i : impl.getInstructions()) ins.add(i);
    int n=0;
    for (int k=0;k<ins.size();k++) {
      Instruction i = ins.get(k);
      if (i.getOpcode()==Opcode.MOVE && i instanceof TwoRegisterInstruction) {
        TwoRegisterInstruction t = (TwoRegisterInstruction)i;
        if (t.getRegisterA()==3 && (t.getRegisterB()==2 || t.getRegisterB()==1)) {
          ins.set(k, new ImmutableInstruction11n(Opcode.CONST_4, 3, 1)); n++;
        }
      }
    }
    if (n==2) {
      int prefReg = impl.getRegisterCount() - 2;
      for (int k=0;k<ins.size();k++) {
        Instruction i = ins.get(k);
        if (i.getOpcode()==Opcode.INVOKE_VIRTUAL && i instanceof ReferenceInstruction
            && ((ReferenceInstruction)i).getReference() instanceof MethodReference
            && ((MethodReference)((ReferenceInstruction)i).getReference()).getName().equals("setSummary")) {
          ins.set(k, new ImmutableInstruction35c(Opcode.INVOKE_VIRTUAL, 2, prefReg, 1, 0, 0, 0,
              new ImmutableMethodReference("Landroidx/preference/Preference;", "setVisible", java.util.Collections.singletonList("Z"), "V")));
        }
      }
      return rebuild(impl, ins);
    }
    return null;
  }

  static MethodImplementation patchEid(MethodImplementation impl) {
    List<Instruction> ins = new ArrayList<>();
    for (Instruction i : impl.getInstructions()) ins.add(i);
    boolean seenIf=false;
    for (int k=0;k<ins.size();k++) {
      Instruction i = ins.get(k);
      if (i.getOpcode()==Opcode.IF_EQZ) { seenIf=true; continue; }
      if (seenIf && i.getOpcode()==Opcode.CONST_4) {
        int lit = ((NarrowLiteralInstruction)i).getNarrowLiteral();
        if (lit==0) {
          int r = ((OneRegisterInstruction)i).getRegisterA();
          ins.set(k, new ImmutableInstruction11n(Opcode.CONST_4, r, 3));
          return rebuild(impl, ins);
        }
      }
    }
    return null;
  }
}
